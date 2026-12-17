"""Create a self-contained Chinese PoE 2 Windows x64 ZIP from a local checkout."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile


HERE = Path(__file__).resolve().parent
LOCALES = Path.home() / "Applications/Path of Building PoE2 中文.app/Contents/Resources/src/Locales"
EXE = "Path of Building-PoE2.exe"
TERMS = (
    "gems.json", "items.json", "monsters.json", "passives.json", "stats.json",
    "tags.json", "ui.json", "uniques.json", "meta.json",
    "LICENSE-PobTools.txt", "SOURCE.txt", "NOTICE.md",
)
LOCAL_FILES = ("Locales/zhCN.lua", "Locales/ExtraZh.lua", "Modules/Localization.lua", "Modules/MacCjkFont.lua")
EXCLUDE = {
    "LaunchInstall.lua", "HeadlessWrapper.lua", "_SimpleGraphic.def.lua",
    "UpdateApply.lua", "UpdateCheck.lua", "Modules/MacTextInput.lua",
}


def portable_paths(main):
    # Only the packaged copy uses portable paths. The launcher overrides
    # neither an explicit user-selected build directory nor a Mac profile.
    for old, new in (
        ('self.userPath = GetScriptPath().."/../User/"', 'self.userPath = GetScriptPath().."/User/"'),
        ('self.defaultBuildPath = self.userPath.."Builds/"',
         'local root = GetScriptPath().."/POB/"\n\tMakeDir(root)\n\t'
         'self.defaultBuildPath = root..latestTreeVersion:gsub("_", ".").."/"'),
    ):
        if main.count(old) != 1:
            raise ValueError("Review Modules/Main.lua before packaging the new version")
        main = main.replace(old, new)
    return main


def assets(source, manifest, terms, cjk):
    # Use the Windows runtime file list, including DLLs and the bundled fonts.
    # Include tracked working-tree files for newer dev assets missing in manifest.xml.
    files = {}
    for node in manifest.findall("File"):
        name = node.attrib["name"]
        if node.get("part") == "runtime":
            files[name.replace("{space}", " ")] = source / "runtime" / name
        elif node.get("part") == "default":
            files[name] = source / name
    tracked = subprocess.check_output(["git", "-C", source, "ls-files", "-z", "--", "src"], text=True)
    for path in tracked.split("\0"):
        if not path:
            continue
        name = path.removeprefix("src/")
        if name.startswith(("Export/", "Locales/")) or name in EXCLUDE:
            continue
        files[name] = source / path
    for name in LOCAL_FILES:
        files[name] = source / "src" / name
    files["LaunchCore.lua"] = files.pop("Launch.lua")
    files["Launch.lua"] = HERE / "Launch.lua"
    meta = json.loads((terms / "meta.json").read_text(encoding="utf-8"))
    if meta.get("source") != "poe2" or meta.get("locale") != "zh-rCN":
        raise ValueError("Expected PoE 2 Simplified Chinese dictionaries")
    for name in TERMS:
        files["Locales/terms/" + name] = terms / name
    glyphs = cjk / "glyphs.lua"
    pages = re.findall(r'"Locales/CJK/(atlas-[0-9]+\.png)"', glyphs.read_text(encoding="utf-8"))
    if not pages:
        raise ValueError("Missing glyph atlas pages")
    for name in ["glyphs.lua", *pages]:
        files["Locales/CJK/" + name] = cjk / name
    for name in (EXE, "SimpleGraphic.dll", "glfw3.dll", "lua-utf8.dll", "lua51.dll"):
        if name not in files:
            raise ValueError(f"Missing Windows runtime file {name}")
    return files


def package(source, terms, cjk, output):
    if output.exists() or output.is_symlink() or output.suffix.lower() != ".zip":
        raise ValueError("Choose an unused .zip output path")
    manifest = ET.parse(source / "manifest.xml")
    version = manifest.find("Version").attrib["number"]
    versions = (source / "src/GameVersions.lua").read_text(encoding="utf-8")
    trees = re.search(r"treeVersionList\s*=\s*\{([^}]+)\}", versions)
    patch = re.findall(r'"(\d+_\d+)"', trees.group(1))[-1].replace("_", ".")
    files = assets(source, manifest, terms, cjk)
    root = f"PoB2-{version}-Windows-x64"
    info = f"""Path of Building 2 中文便携版  {version}  ·  天赋树 {patch}

请将整个文件夹解压到可写目录，例如 D:\\Games，双击 {EXE} 启动。
左下角可切换简体中文和英文。部分新词条保留英文。也可用 Ctrl+V 粘贴中文。
构筑默认保存在 POB\\{patch}，设置保存在 User。自选路径可在设置中调整。
本包已关闭自动更新。升级前备份构筑，解压到新文件夹。请勿公开分享包含账号信息的 User 文件夹。

游戏数据与资源版权属于 Grinding Gear Games。本包为个人使用的非官方社区工具。
授权及词典来源见 LICENSE.md 和 Locales\\terms 下的 NOTICE.md、SOURCE.txt。
"""
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        candidate = Path(temp) / output.name
        with zipfile.ZipFile(candidate, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=5) as archive:
            archive.writestr(root + "/User/", b"")
            archive.writestr(f"{root}/POB/{patch}/", b"")
            archive.writestr(root + "/Launch.cfg", b"")
            archive.writestr(root + "/UpdateCheck.lua", 'return "none"\n')
            archive.writestr(root + "/manifest.xml",
                             f'<PoBVersion><Version number="{version}" platform="win32" /></PoBVersion>\n')
            archive.writestr(root + "/开始使用.txt", info.replace("\n", "\r\n").encode("utf-8-sig"))
            for name, path in sorted(files.items()):
                if path.is_symlink() or not path.is_file():
                    raise ValueError(f"Missing or linked source file {path}")
                if name == "Modules/Main.lua":
                    archive.writestr(root + "/" + name, portable_paths(path.read_text(encoding="utf-8")))
                else:
                    archive.write(path, root + "/" + name)
        with zipfile.ZipFile(candidate) as archive:
            bad = archive.testzip()
            if bad:
                raise ValueError(f"ZIP verification failed for {bad}")
        candidate.rename(output)
    print(output, output.stat().st_size, hashlib.sha256(output.read_bytes()).hexdigest())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=HERE.parent, help="PoE2 Git checkout")
    parser.add_argument("--terms", type=Path, default=LOCALES / "terms")
    parser.add_argument("--cjk", type=Path, default=LOCALES / "CJK")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    package(args.source, args.terms, args.cjk, args.output)
