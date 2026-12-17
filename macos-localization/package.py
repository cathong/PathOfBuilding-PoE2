"""Build a separate Apple Silicon PoE 2 app using a signed native PoB runtime."""

import argparse
import hashlib
import json
import plistlib
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path


HERE = Path(__file__).resolve().parent
APP_NAME = "Path of Building PoE2 中文"
EXECUTABLE = "Path of Building PoE2 Zh"
APP_ID = "local.cathong.PathOfBuildingPoE2Zh"
SUPPORT_DIR = "PathOfBuildingPoE2Zh"
DYLIBS = (
    "libSimpleGraphic.dylib", "libEGL.dylib", "libGLESv2.dylib",
    "lcurl.dylib", "lua-utf8.dylib", "lzip.dylib", "socket.dylib",
)
DOCS = ("changelog.txt", "help.txt", "LICENSE.md")
TERMS = (
    "ui.json", "items.json", "stats.json", "gems.json", "passives.json",
    "uniques.json", "tags.json", "monsters.json", "meta.json",
    "LICENSE-PobTools.txt", "SOURCE.txt", "NOTICE.md",
)

# The upstream mac_entry.lua manages automatic updates and is intentionally
# omitted. English updates replace localized files and can include Windows DLLs.
MAC_ENTRY = """\
local locale = require("Modules.Localization")
locale.macFont = require("Modules.MacCjkFont")
locale.SetLanguage("zh-CN")
dofile("Launch.lua")

local inputOK, inputError = pcall(function()
	require("Modules.MacTextInput")(launch)
end)
if not inputOK then ConPrintf("Could not initialize Mac text input: %s", inputError) end

-- Also block manual and periodic update checks if the manifest changes.
function launch:CheckForUpdate()
	self.lastUpdateCheck = GetTime()
end

function launch:ApplyUpdate() end
"""


def run(*args):
    subprocess.run(args, check=True)


def git(root, *args):
    return subprocess.check_output(["git", "-C", root, *args], text=True)


def copy_sources(source, resources):
    # Copy working files so that a preview can include uncommitted changes.
    # Keep ignored settings, OAuth responses and saved builds out of the bundle.
    tracked = git(source, "ls-files", "-z", "--", "src", "runtime/lua", "runtime/SimpleGraphic")
    additions = git(source, "ls-files", "-z", "--others", "--exclude-standard", "--",
                    "src/Locales/*.lua", "src/Modules/*.lua", "src/Classes/*.lua")
    for relative in (tracked + additions).split("\0"):
        if not relative or relative.startswith(("src/Locales/CJK/", "src/Locales/terms/")):
            continue
        path = source / relative
        if not path.is_file() or path.is_symlink():
            raise ValueError(f"Expected a regular source file at {path}")
        target = resources / relative.removeprefix("runtime/")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(path, target)

    src = resources / "src"
    for required in ("Launch.lua", "Modules/Localization.lua", "Modules/MacCjkFont.lua",
                     "Modules/MacTextInput.lua", "Locales/zhCN.lua", "Locales/ExtraZh.lua"):
        if not (src / required).exists():
            raise ValueError(f"Missing PoE 2 source or translation data at {required}")
    for name in DOCS:
        shutil.copyfile(source / name, resources / name)
    shutil.copyfile(source / "manifest.xml", src / "manifest.xml")
    (src / "mac_entry.lua").write_text(MAC_ENTRY, encoding="utf-8")
    # Launch.lua's first.run path directly loads this file, bypassing
    # launch:CheckForUpdate. Only change the staged copy.
    (src / "UpdateCheck.lua").write_text('return "none"\n', encoding="utf-8")


def copy_terms(terms, base_app, src):
    if terms is None:
        relative = Path("Contents/Resources/src/Locales/terms")
        terms = base_app / relative
        if not terms.is_dir():
            terms = Path.home() / "Applications" / f"{APP_NAME}.app" / relative
    if not terms.is_dir():
        raise ValueError("No installed PoE 2 dictionaries found. Provide a directory with --terms.")
    dest = src / "Locales/terms"
    dest.mkdir()
    for name in TERMS:
        path = terms / name
        if not path.is_file() or path.is_symlink():
            raise ValueError(f"Missing translation data or license file at {path}")
        shutil.copyfile(path, dest / name)
    meta = json.loads((dest / "meta.json").read_text(encoding="utf-8"))
    if meta.get("source") != "poe2" or meta.get("locale") != "zh-rCN":
        raise ValueError("Use the Simplified Chinese PoE 2 dictionaries.")


def generate_glyphs(src, work):
    locales = src / "Locales"
    dictionaries = sorted(p for p in locales.rglob("*")
                          if p.suffix.lower() in (".lua", ".json", ".tsv", ".po", ".txt"))
    run(sys.executable, HERE / "codepoints.py", work / "codepoints.txt",
        src / "Modules/Localization.lua", *dictionaries)
    run("/usr/bin/swiftc", "-O", "-module-cache-path", work / "module-cache",
        "-o", work / "generate", HERE / "generate.swift")
    run(work / "generate", work / "codepoints.txt", locales)


def source_digest(src):
    # A release number alone cannot distinguish local translation fixes.
    digest = hashlib.sha256()
    for path in sorted(src.rglob("*")):
        if path.is_file():
            digest.update(str(path.relative_to(src)).encode() + b"\0")
            digest.update(hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def build_launcher(port, work, exe, support_dir, marker):
    launcher = (port / "macos/launcher.cpp").read_text()
    # In dev mode the upstream help viewer opens ../help.txt and siblings.
    anchor = '        setenv("POB_MAC_USER_DIR", appSupport->c_str(), 1);'
    if launcher.count(anchor) != 1:
        raise ValueError("Unexpected macOS launcher. Check the PathOfBuilding-Mac version.")
    launcher = launcher.replace(anchor, r'''        for (const char* filename : {"changelog.txt", "help.txt", "LICENSE.md"}) {
            std::error_code ec;
            fs::copy_file(bundleResourcesPath / filename, *appSupport / filename,
                          fs::copy_options::overwrite_existing, ec);
            if (ec) {
                std::fprintf(stderr, "Unable to copy %s: %s\n", filename, ec.message().c_str());
                return 1;
            }
        }
''' + anchor)
    (work / "launcher.cpp").write_text(launcher)
    run("/usr/bin/clang++", "-std=c++17", "-O2", "-arch", "arm64", "-mmacosx-version-min=11.0",
        f'-DPOB_BUNDLE_VERSION_STRING="{marker}"', '-DPOB_MAC_VERSION_STRING="dev"',
        f'-DPOB_APP_SUPPORT_DIR="{support_dir}"', work / "launcher.cpp", "-o", exe)


def package(source, base_app, port, output, preview, terms):
    if output.exists() or output.is_symlink() or output.suffix != ".app":
        raise ValueError("Choose an unused output path ending in .app.")
    if base_app in output.parents or (source / "src") in output.parents:
        raise ValueError("Build outside the runtime app and src directory.")
    manifest = ET.parse(source / "manifest.xml")
    version = manifest.find("Version").attrib["number"]
    if not any("PathOfBuilding-PoE2/" in e.get("url", "") for e in manifest.findall("Source")):
        raise ValueError("The source must be a PathOfBuilding-PoE2 checkout.")
    revision = git(source, "rev-parse", "HEAD").strip()
    port_revision = git(port, "rev-parse", "HEAD").strip()
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", base_app)
    support_dir = SUPPORT_DIR + ("-Preview" if preview else "")
    name = APP_NAME + (" 预览" if preview else "")
    output.parent.mkdir(parents=True, exist_ok=True)

    # No edits to the original app or the checkout. Publish only after signing.
    with tempfile.TemporaryDirectory(dir=output.parent, prefix=".pob2-zh-") as temporary:
        work = Path(temporary)
        app = work / output.name
        contents = app / "Contents"
        binaries = contents / "MacOS"
        resources = contents / "Resources"
        binaries.mkdir(parents=True)
        resources.mkdir()
        for filename in DYLIBS:
            library = base_app / "Contents/MacOS" / filename
            run("/usr/bin/lipo", library, "-verify_arch", "arm64")
            shutil.copy(library, binaries / filename)
        shutil.copyfile(base_app / "Contents/Resources/cacert.pem", resources / "cacert.pem")
        shutil.copyfile(port / "macos/AppIcon.icns", resources / "AppIcon.icns")
        shutil.copyfile(port / "LICENSE", resources / "LICENSE-PathOfBuilding-Mac.txt")
        copy_sources(source, resources)
        copy_terms(terms, base_app, resources / "src")
        generate_glyphs(resources / "src", work)
        digest = source_digest(resources / "src")
        marker = f"{version}-{revision[:8]}-zh-{digest[:16]}"
        build_launcher(port, work, binaries / EXECUTABLE, support_dir, marker)
        info = {
            "CFBundleDevelopmentRegion": "zh_CN",
            "CFBundleLocalizations": ["zh_CN", "en"],
            "CFBundleExecutable": EXECUTABLE,
            "CFBundleIconFile": "AppIcon",
            "CFBundleIdentifier": APP_ID + (".preview" if preview else ""),
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": name,
            "CFBundleDisplayName": name,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": version,
            "LSMinimumSystemVersion": "11.0",
            "NSHighResolutionCapable": True,
            "NSPrincipalClass": "NSApplication",
            "PoBAppSupportDirectory": support_dir,
            "PoBChinesePreview": preview,
            "PoBMacPortCommit": port_revision,
            "PoBSourceCommit": revision,
            "PoBPackagedSourceSHA256": digest,
        }
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        run("/usr/bin/codesign", "--options", "runtime", "--timestamp=none",
            "--entitlements", port / "macos/entitlements.plist", "--sign", "-", app)
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
        app.rename(output)
    print(f"Built {output} ({marker}, Application Support/{support_dir})")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=HERE.parent, help="Localized PoE 2 Git checkout")
    parser.add_argument("--base-app", required=True, type=Path, help="Signed arm64 PoB app for native libraries")
    parser.add_argument("--port", required=True, type=Path, help="PathOfBuilding-Mac Git checkout")
    parser.add_argument("--terms", type=Path, help="PoE 2 zh-rCN dictionaries and licenses (default: installed PoE 2 app)")
    parser.add_argument("--output", required=True, type=Path, help="New .app path")
    parser.add_argument("--preview", action="store_true", help="Use a separate app identity and profile")
    args = parser.parse_args()
    package(args.source.resolve(), args.base_app.resolve(), args.port.resolve(),
            args.output.absolute(), args.preview, args.terms)
