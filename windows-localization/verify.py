"""Check a trusted local build of the Windows ZIP in a temporary directory."""

import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zipfile


HERE = Path(__file__).resolve().parent


def verify(source, archive, luajit):
    with tempfile.TemporaryDirectory(dir=archive.parent) as temp:
        with zipfile.ZipFile(archive) as bundle:
            names = bundle.namelist()
            assert len(names) == len({name.casefold() for name in names})
            for name in names:
                assert ".." not in Path(name).parts and not Path(name).is_absolute()
                assert not name.endswith(("Update.exe", "MacTextInput.lua", "first.run", ".dylib", ".log"))
                if "/User/" in name or "/POB/" in name:
                    assert name.endswith("/")
                if name.lower().endswith(".xml"):
                    assert name.endswith("/manifest.xml")
            bundle.extractall(temp)
        root, = Path(temp).iterdir()
        binaries = [*root.glob("*.exe"), *root.glob("*.dll")]
        assert (root / "Path of Building-PoE2.exe") in binaries
        for path in binaries:
            expected = source / "runtime" / path.name.replace(" ", "{space}")
            blob = path.read_bytes()
            assert blob == expected.read_bytes() and blob[:2] == b"MZ", path
            offset = struct.unpack_from("<I", blob, 0x3C)[0]
            assert blob[offset:offset + 6] == b"PE\0\0\x64\x86", path
        print(f"PASS {len(names)} ZIP entries and {len(binaries)} original x64 binaries", flush=True)
        for name in ("HeadlessWrapper.lua", "_SimpleGraphic.def.lua"):
            shutil.copyfile(source / "src" / name, root / name)
        env = dict(os.environ, LUA_PATH="./?.lua;./lua/?.lua;./lua/?/init.lua;;")
        for mode in ("new", "reopen"):
            subprocess.run([luajit, HERE / "smoke.lua", mode], cwd=root, env=env,
                           stdin=subprocess.DEVNULL, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=HERE.parent)
    parser.add_argument("--luajit", default="luajit")
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    verify(args.source, args.archive, args.luajit)
