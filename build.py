"""Build ReBiil.dylib for arm64; package.py handles the pinned IPA."""
from pathlib import Path
import argparse
import platform
import subprocess

build = Path("build")
mac = platform.system() == "Darwin"
flags = ["-target", "arm64-apple-ios15.0", "-fobjc-arc", "-fblocks", "-Oz",
         "-Wall", "-Wextra", "-Werror", "-Wno-unused-parameter", "-fvisibility=hidden"]
frameworks = ["UIKit", "Foundation", "CoreGraphics", "QuartzCore"]
links = [word for name in frameworks for word in ("-framework", name)]
target = "@rpath/ReBiil.dylib"


def run(*cmd):
    subprocess.run(cmd, check=True)


def build_lib():
    p = argparse.ArgumentParser()
    p.add_argument("--sdk", type=Path, default=build/"sdk-cache/iPhoneOS16.5.sdk")
    p.add_argument("--clang", default="clang")
    p.add_argument("--lld", default="ld.lld")
    opt = p.parse_args()
    build.mkdir(exist_ok=True)
    lib = build / "ReBiil.dylib"
    if mac:
        run("xcrun", "--sdk", "iphoneos", "clang", *flags, "-dynamiclib",
            "-Wl,-install_name," + target, "ReBiil.m", *links, "-o", lib)
    else:
        sdk = opt.sdk.resolve(strict=True)
        obj = build / "ReBiil.o"
        run(opt.clang, *flags, "-isysroot", sdk, "-c", "ReBiil.m", "-o", obj)
        run(opt.lld, "-flavor", "darwin", "-arch", "arm64", "-dylib", "-platform_version",
            "ios", "15.0", "16.5", "-syslibroot", sdk, "-lSystem.B", "-lobjc.A", *links,
            "-adhoc_codesign", "-install_name", target, "-o", lib, obj)
    print("Built", lib, lib.stat().st_size)


if __name__ == "__main__":
    build_lib()
