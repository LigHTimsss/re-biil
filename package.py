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
PLIST = APP + "Info.plist"
MODULE = APP + "Frameworks/ReBiil.dylib"
LOAD = b"@executable_path/Frameworks/ReBiil.dylib"
BUILD = Path("build")
PRODUCT = BUILD / "re-biil-9.4.0-v0.4.1-unsigned.ipa"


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
                if key in (b"__init_offsets", b"__mod_init_func") and size and off+size <= len(lib):
                    has_init = True
    check(has_init and b"UIKit" in dirs and b"Foundation" in dirs, "Missing initializer or UI dependency")
    for word in [b"BBPhoneTabBar", b"BBListHome18HomeViewController", b"UIGlassEffect",
                 b"UIGlassContainerEffect", b"BFCTabScrollView", b"RBTopBlurBackdrop", b"visibleButtons",
                 b"RBPageAppearance", b"advanceSearch", b"restoreFeedInsets", b"RBFeedInsets",
                 b"clearTopHeaderChromeInHost:safeTop:", b"placeStatusBarBlurForHost:width:safeTop:",
                 b"_pagerHostFrame"]:
        check(word in lib, "Missing module symbol " + repr(word))


# Only the upward-pan decision in BBListHome on this exact build. Its two paths
# pass a boolean into the same layout method. Use the existing expanded state
# for both. Do not change the shared fold method or the refresh callbacks.
PAN_DECISION = 0x2426360
EXPANDED = bytes.fromhex("00008052")
PAN_CONTEXT = bytes.fromhex(
    "0820601e ad000054 0821601e 05020054 20008052 06000014 df0e00f1"
    " e1000054 0820601e a1000054 00008052 21008052 02008052 d9d3ff97"
)


def patch(host):
    check(hashlib.sha256(host).hexdigest() == HOST, "Only the exact original arm64 slice is supported")
    check(host[PAN_DECISION-16:PAN_DECISION+40] == PAN_CONTEXT, "Home pan handler mismatch")
    check(host[PAN_DECISION+24:PAN_DECISION+28] == EXPANDED, "Unexpected expanded state")
    count, size = struct.unpack_from("<II", host, 16)
    first_section = len(host)
    for cmd, e in commands(host, 2):
        if cmd == 25:
            for _, off, _ in sections(e):
                if off:
                    first_section = min(first_section, off)
        if cmd == 0x2c:
            check(u32(e, 16) == 0, "Encrypted input unsupported")
    end = 32 + size
    width = (24 + len(LOAD) + 1 + 7) & ~7
    check(end + width <= first_section and not any(host[end:end+width]), "No free header padding")
    record = struct.pack("<6I", 0xc, width, 24, 2, 0x10000, 0x10000) + LOAD
    header = bytearray(host[:end])
    struct.pack_into("<II", header, 16, count + 1, size + width)
    return bytes(header) + record.ljust(width, b"\0"), end + width


def patch_plist(raw_plist):
    info = plistlib.loads(raw_plist)
    info["UIDesignRequiresCompatibility"] = False
    return plistlib.dumps(info, fmt=plistlib.FMT_BINARY)


def pack(ipa, lib, output, native_glass_plist=False):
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
                    for pos in range(start, PAN_DECISION, 1024 * 1024):
                        dst.write(view[pos:min(pos + 1024 * 1024, PAN_DECISION)])
                    dst.write(EXPANDED)
                    for pos in range(PAN_DECISION + 4, len(view), 1024 * 1024):
                        dst.write(view[pos:pos + 1024 * 1024])
                del view, original
            elif native_glass_plist and item.filename == PLIST:
                patched = patch_plist(source.read(item))
                out.writestr(meta, patched, compress_type=ZIP_DEFLATED)
            else:
                with source.open(item) as src, out.open(meta, "w") as dst:
                    shutil.copyfileobj(src, dst, 1024 * 1024)
        dylib = ZipInfo(MODULE, source.getinfo(EXE).date_time)
        dylib.create_system = 3
        dylib.external_attr = 0o100755 << 16
        out.writestr(dylib, lib, compress_type=ZIP_DEFLATED)


def verify(ipa, lib, output, native_glass_plist=False):
    validate_module(lib)
    with ZipFile(ipa) as src, ZipFile(output) as out:
        expected = src.namelist() + [MODULE]
        check(len(set(expected)) == len(expected) and out.namelist() == expected, "Unexpected inventory")
        check(out.read(MODULE) == lib and out.getinfo(MODULE).external_attr >> 16 == 0o100755, "Module mismatch")
        info = plistlib.loads(out.read(PLIST))
        check(info["CFBundleVersion"] == "90400100", "Wrong CFBundleVersion")
        if native_glass_plist:
            check(info.get("UIDesignRequiresCompatibility") is False, "Expected UIDesignRequiresCompatibility=False")
        else:
            check(info.get("UIDesignRequiresCompatibility") is True, "Wrong UI configuration")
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
                        block = actual.read(1024 * 1024)
                        expected_block = original[p:p+1024 * 1024]
                        if p <= PAN_DECISION < p + len(expected_block):
                            i = PAN_DECISION - p
                            check(block[i:i+4] == EXPANDED, "Unexpected home navigation state")
                            check(expected_block[i] == 0x20, "Unexpected original decision")
                            expected_block = expected_block[:i] + bytes(1) + expected_block[i+1:]
                        check(block == expected_block, "Unexpected host change")
                    check(not actual.read(1), "Unexpected host trailer")
                del original
            elif native_glass_plist and item.filename == PLIST:
                check(out.read(PLIST) == patch_plist(src.read(PLIST)), "Plist patch mismatch")
            else:
                check(src.read(item) == out.read(item.filename), "Resource changed: " + item.filename)
        unchanged = len(expected) - (3 if native_glass_plist else 2)
        extra = ", one Info.plist update" if native_glass_plist else ""
        print(f"Verified {len(expected)} members, {unchanged} byte-identical, one header update, one home scroll decision{extra}, one new library.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--verify-only", action="store_true")
    parser.add_argument("--native-glass-plist", action="store_true",
                        help="Set UIDesignRequiresCompatibility=False in Info.plist to unlock full iOS 26 Liquid Glass")
    args = parser.parse_args()
    check(sha(args.ipa) == ARCHIVE, "Input SHA-256 is not the supported 9.4.0 IPA")
    library = (BUILD / "ReBiil.dylib").read_bytes()
    validate_module(library)
    if not args.verify_only:
        stage = PRODUCT.with_suffix(".tmp")
        pack(args.ipa, library, stage, native_glass_plist=args.native_glass_plist)
        verify(args.ipa, library, stage, native_glass_plist=args.native_glass_plist)
        stage.replace(PRODUCT)
    else:
        verify(args.ipa, library, PRODUCT, native_glass_plist=args.native_glass_plist)
    digest = sha(PRODUCT)
    print(PRODUCT, PRODUCT.stat().st_size, digest)
    if not args.verify_only:
        PRODUCT.with_suffix(".ipa.sha256").write_text(digest + "  " + PRODUCT.name + "\n", encoding="ascii")
