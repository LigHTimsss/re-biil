"""Build and verify the re-biil 9.4.0 sideload package. Python 3.10+."""
import argparse
import copy
import hashlib
from pathlib import Path
import plistlib
import shutil
import struct
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ARCHIVE = "d16298b81a0add2c92abe555a5814528fae2e1e239fde3cf9d80f68b1971da30"
HOST = "9fe3d1472d6ecddb42ce576dc6acd8bf7aa26cbe19b5ce57549124a8a6d6d253"
APP = "Payload/bili-universal.app/"
EXE = APP + "bili-universal"
MODULE = APP + "Frameworks/ReBiil.dylib"
LOAD = b"@executable_path/Frameworks/ReBiil.dylib"
BUILD = Path("build")
PRODUCT = BUILD / "re-biil-9.4.0-v0.1.1-unsigned.ipa"


def check(test, message):
    if not test:
        raise ValueError(message)


def sha(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def u32(b, at):
    return struct.unpack_from("<I", b, at)[0]


def commands(b, kind):
    check(u32(b, 0) == 0xfeedfacf and u32(b, 4) == 0x100000c, "Expected thin arm64")
    check(u32(b, 12) == kind, "Wrong Mach-O file type")
    pos = 32
    end = pos + u32(b, 20)
    for _ in range(u32(b, 16)):
        cmd, size = struct.unpack_from("<II", b, pos)
        check(size >= 8 and size % 8 == 0 and pos + size <= end, "Bad load command")
        yield cmd, b[pos:pos+size]
        pos += size
    check(pos == end, "Load command table size mismatch")


def sections(seg):
    for i in range(u32(seg, 64)):
        p = 72 + 80 * i
        yield seg[p:p+16].rstrip(b"\0"), u32(seg, p + 48), struct.unpack_from("<Q", seg, p+40)[0]


def validate_module(lib):
    dirs = set()
    has_init = False
    for cmd, entry in commands(lib, 6):
        if cmd in (12, 13, 0x80000018):
            name = entry[u32(entry, 8):].split(b"\0", 1)[0]
            if cmd == 13:
                check(name == b"@rpath/ReBiil.dylib", "Unexpected install name")
            else:
                check(name.startswith((b"/usr/lib/", b"/System/Library/Frameworks/")), "Unexpected dependency")
                dirs.add(name.split(b"/")[-1])
        if cmd == 25:
            for key, off, size in sections(entry):
                if key in (b"__init_offsets", b"__mod_init_func") and size and off+size<=len(lib):
                    has_init = True
    check(has_init and b"UIKit" in dirs and b"Foundation" in dirs, "Missing initializer or UI dependency")
    for word in [b"BBPhoneTabBar", b"BBListHome18HomeViewController", b"UIGlassEffect", b"BFCTabScrollView", b"RB 0.1.1", b"visibleButtons"]:
        check(word in lib, "Missing module symbol " + repr(word))


def patch(host):
    check(hashlib.sha256(host).hexdigest() == HOST, "Only the exact original arm64 slice is supported")
    count, size = struct.unpack_from("<II", host, 16)
    first_section = len(host)
    for cmd, e in commands(host, 2):
        if cmd == 25:
            for _, off, _ in sections(e):
                if off:
                    first_section = min(first_section, off)
        if cmd == 0x2c:
            check(u32(e, 16) == 0, "Encrypted input unsupported")
    # Standard embedded library dependency. The app and all nested libraries must be re-signed together.
    end = 32 + size
    width = (24 + len(LOAD) + 1 + 7) & ~7
    check(end + width <= first_section and not any(host[end:end+width]), "No free header padding")
    record = struct.pack("<6I", 0xc, width, 24, 2, 0x10000, 0x10000) + LOAD
    header = bytearray(host[:end])
    struct.pack_into("<II", header, 16, count + 1, size + width)
    return bytes(header) + record.ljust(width, b"\0"), end + width


def pack(ipa, lib, output):
    with ZipFile(ipa) as source, ZipFile(output, "w", compression=ZIP_DEFLATED, compresslevel=6) as out:
        check(MODULE not in source.namelist(), "Module already present")
        for item in source.infolist():
            meta = copy.copy(item)
            if item.filename == EXE:
                original = source.read(item)
                header, start = patch(original)
                with out.open(meta, "w") as dst:
                    dst.write(header)
                    view = memoryview(original)
                    for pos in range(start, len(view), 1024 * 1024):
                        dst.write(view[pos:pos + 1024 * 1024])
                del view, original
            else:
                with source.open(item) as src, out.open(meta, "w") as dst:
                    shutil.copyfileobj(src, dst, 1024 * 1024)
        dylib = ZipInfo(MODULE, source.getinfo(EXE).date_time)
        dylib.create_system = 3
        dylib.external_attr = 0o100755 << 16
        out.writestr(dylib, lib, compress_type=ZIP_DEFLATED)


def verify(ipa, lib, output):
    validate_module(lib)
    with ZipFile(ipa) as src, ZipFile(output) as out:
        expected = src.namelist() + [MODULE]
        check(len(set(expected)) == len(expected) and out.namelist() == expected, "Unexpected inventory")
        check(out.read(MODULE) == lib and out.getinfo(MODULE).external_attr >> 16 == 0o100755, "Module mismatch")
        info = plistlib.loads(out.read(APP + "Info.plist"))
        check(info["CFBundleVersion"] == "90400100" and info["UIDesignRequiresCompatibility"], "Wrong UI configuration")
        for item in src.infolist():
            check(out.getinfo(item.filename).external_attr == item.external_attr, "File mode changed: " + item.filename)
            if item.filename == EXE:
                original = src.read(item)
                prefix, start = patch(original)
                entries = list(commands(prefix, 2))
                check(entries[-1][0] == 0xc and entries[-1][1][24:].rstrip(b"\0") == LOAD, "Missing required module load")
                with out.open(EXE) as actual:
                    check(actual.read(start) == prefix, "Wrong executable header")
                    for p in range(start, len(original), 1024 * 1024):
                        check(actual.read(1024 * 1024) == original[p:p+1024 * 1024], "Host code or data changed")
                    check(not actual.read(1), "Unexpected host trailer")
                del original
            else:
                check(src.read(item) == out.read(item.filename), "Resource changed: " + item.filename)
        print(f"Verified {len(expected)} members, {len(expected)-2} byte-identical, one header update, one new library.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    check(sha(args.ipa) == ARCHIVE, "Input SHA-256 is not the supported 9.4.0 IPA")
    library = (BUILD / "ReBiil.dylib").read_bytes()
    validate_module(library)
    if not args.verify_only:
        stage = PRODUCT.with_suffix(".tmp")
        pack(args.ipa, library, stage)
        verify(args.ipa, library, stage)
        stage.replace(PRODUCT)
    else:
        verify(args.ipa, library, PRODUCT)
    digest = sha(PRODUCT)
    print(PRODUCT, PRODUCT.stat().st_size, digest)
    if not args.verify_only:
        PRODUCT.with_suffix(".ipa.sha256").write_text(digest + "  " + PRODUCT.name + "\n", encoding="ascii")
