#!/usr/bin/env python3
"""把 CodaDurationTweak.dylib 注入未签名 Coda IPA，产出未签名 IPA（用户整包重签）。

用法：
    pip install lief
    python3 tools/inject.py Coda.ipa CodaDurationTweak.dylib [-o Coda-injected.ipa]

做法：解包 IPA -> dylib 放进 <App>.app/Frameworks/ -> LIEF 给主程序加
LC_LOAD_DYLIB @executable_path/Frameworks/CodaDurationTweak.dylib -> 重新打包。
已注入过则只替换 dylib，不重复加加载命令。
"""
import argparse
import plistlib
import shutil
import sys
import tempfile
import zipfile
from pathlib import Path

DYLIB_NAME = "CodaDurationTweak.dylib"
LOAD_PATH = f"@executable_path/Frameworks/{DYLIB_NAME}"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("dylib", type=Path)
    parser.add_argument("-o", "--output", type=Path, default=None)
    args = parser.parse_args()

    try:
        import lief
    except ImportError:
        print("缺 LIEF：pip install lief", file=sys.stderr)
        return 1
    if not args.ipa.is_file() or not args.dylib.is_file():
        print("IPA 或 dylib 不存在", file=sys.stderr)
        return 1
    output = args.output or args.ipa.with_name(args.ipa.stem + "-injected.ipa")

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        with zipfile.ZipFile(args.ipa) as zf:
            zf.extractall(root)
        apps = list((root / "Payload").glob("*.app"))
        if len(apps) != 1:
            print(f"Payload 下 .app 数量异常：{len(apps)}", file=sys.stderr)
            return 1
        app = apps[0]
        with open(app / "Info.plist", "rb") as fh:
            info = plistlib.load(fh)
        executable = app / info["CFBundleExecutable"]
        print(f"宿主：{app.name} 主程序 {executable.name} "
              f"BundleID {info.get('CFBundleIdentifier')} 版本 {info.get('CFBundleShortVersionString')}")

        frameworks = app / "Frameworks"
        frameworks.mkdir(exist_ok=True)
        shutil.copy2(args.dylib, frameworks / DYLIB_NAME)

        binary = lief.MachO.parse(str(executable))
        if binary is None:
            print("主程序不是 Mach-O", file=sys.stderr)
            return 1
        # fat binary 时 lief 返回 FatBinary，逐 slice 处理
        slices = list(binary) if hasattr(binary, "__iter__") else [binary]
        for macho in slices:
            existing = [lib.name for lib in macho.libraries]
            if LOAD_PATH in existing:
                print("已注入过，只替换 dylib")
            else:
                macho.add_library(LOAD_PATH)
                print(f"已加 LC_LOAD_DYLIB {LOAD_PATH}")
        binary.write(str(executable))

        if output.exists():
            output.unlink()
        with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as zf:
            for path in sorted(root.rglob("*")):
                if path.is_file():
                    zf.write(path, path.relative_to(root))
    print(f"产出未签名 IPA：{output}（{output.stat().st_size} 字节），整包重签后安装")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
