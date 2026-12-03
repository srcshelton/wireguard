#!/usr/bin/env python3
"""Generate and read synthetic fixtures using independent archive implementations."""
import bz2
import gzip
import io
import lzma
from pathlib import Path
import plistlib
import shutil
import subprocess
import struct
import sys
import tarfile
import zipfile

try:
    from compression import zstd
    zstd_encode, zstd_decode = zstd.compress, zstd.decompress
except ImportError:
    zstd_tool = shutil.which("zstd")
    if not zstd_tool:
        sys.exit("Archive interoperability tests require zstd on PATH or Python with compression.zstd.")

    def zstd_encode(data):
        return subprocess.check_output([zstd_tool, "-q", "-c"], input=data)

    def zstd_decode(data):
        return subprocess.check_output([zstd_tool, "-q", "-dc"], input=data)


root = Path(sys.argv[2])
profiles = {"Home.conf": b"home profile\n", "Café.conf": "café profile\n".encode()}
codecs = {
    "tar": (bytes, bytes), "tar.gz": (gzip.compress, gzip.decompress),
    "tar.bz2": (bz2.compress, bz2.decompress), "tar.xz": (lzma.compress, lzma.decompress),
    "tar.zst": (zstd_encode, zstd_decode)
}


def make_tar(entries):
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w", format=tarfile.PAX_FORMAT) as archive:
        for name, value in entries:
            info = tarfile.TarInfo(name)
            if isinstance(value, str):
                info.type = tarfile.SYMTYPE
                info.linkname = value
                archive.addfile(info)
            else:
                info.size = len(value)
                archive.addfile(info, io.BytesIO(value))
    return buffer.getvalue()


def prepare():
    entries = [("./profiles/" + name, data) for name, data in profiles.items()]
    entries += [("./__MACOSX/._Home.conf", b"metadata"), ("readme", b"ignore")]
    with zipfile.ZipFile(root / "other.zip", "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for name, value in entries:
            archive.writestr(name, value)
    # Legacy minizip sent UTF-8 without bit 11; older DOS writers used CP437.
    legacy = io.BytesIO()
    with zipfile.ZipFile(legacy, "w") as archive:
        for name, data in profiles.items():
            archive.writestr(name, data)
    original = bytearray(legacy.getvalue())
    for signature, flags in [(b"PK\x03\x04", 6), (b"PK\x01\x02", 8)]:
        pos = original.find(signature)
        while pos >= 0:
            word, = struct.unpack_from("<H", original, pos + flags)
            struct.pack_into("<H", original, pos + flags, word & ~0x800)
            pos = original.find(signature, pos + len(signature))
    (root / "legacy-utf8.zip").write_bytes(original)
    # Both in-place replacements must keep the same byte count and directory offsets.
    cp437 = io.BytesIO()
    with zipfile.ZipFile(cp437, "w") as archive:
        archive.writestr("Home.conf", profiles["Home.conf"])
        archive.writestr("Cafe.conf", profiles["Café.conf"])
    (root / "legacy-cp437.zip").write_bytes(cp437.getvalue().replace(b"Cafe.conf", b"Caf\x82.conf"))
    tar = make_tar(entries)
    for extension, (encode, _) in codecs.items():
        encoded = encode(tar)
        (root / ("other." + extension)).write_bytes(encoded)
        if extension != "tar":
            (root / ("reject-truncated." + extension)).write_bytes(encoded[:-8])
            (root / ("reject-content." + extension)).write_bytes(encode(b"plain document"))
    (root / "reject-mislabeled.tar.gz").write_bytes(bz2.compress(tar))
    (root / "reject-after-end.tar").write_bytes(tar + tar)
    for label, invalid in [
            ("parent", [("../Home.conf", b"x")]), ("link", [("Home.conf", "/unread")]),
            ("duplicate", [("x/A.conf", b"one"), ("a.conf", b"two")]),
            ("oversize", [("Home.conf", bytes(1048577))]),
            ("entries", [(f"file-{i}", b"") for i in range(1025)])]:
        (root / ("reject-" + label + ".tar")).write_bytes(make_tar(invalid))
        with zipfile.ZipFile(root / ("reject-" + label + ".zip"), "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for name, data in invalid:
                if isinstance(data, str):
                    link = zipfile.ZipInfo(name)
                    link.external_attr = 0o120777 << 16
                    archive.writestr(link, data)
                else:
                    archive.writestr(name, data)
    # Input size, total decoded payload (including ignored files) and decoded envelope size.
    with (root / "reject-large.tar").open("wb") as stream:
        stream.truncate(32 * 1024 * 1024 + 1)
    with zipfile.ZipFile(root / "reject-total.zip", "w", compression=zipfile.ZIP_DEFLATED) as archive:
        block = bytes(1024 * 1024)
        for i in range(17):
            archive.writestr(f"ignored/{i}.bin", block)
    with gzip.open(root / "reject-envelope.tar.gz", "wb") as stream:
        for _ in range(33):
            stream.write(block)
    with zipfile.ZipFile(root / "reject-crc.zip", "w", compression=zipfile.ZIP_STORED) as archive:
        archive.writestr("Home.conf", b"KNOWN")
    source = (root / "reject-crc.zip").read_bytes()
    (root / "reject-crc.zip").write_bytes(source.replace(b"KNOWN", b"OTHER"))


def verify():
    app = Path(__file__).resolve().parents[2] / "Sources/WireGuardApp/UI"
    for platform in ("macOS", "iOS"):
        with (app / platform / "Info.plist").open("rb") as stream:
            info = plistlib.load(stream)
        declaration, = [d for d in info["UTImportedTypeDeclarations"]
                        if "b64" in d["UTTypeTagSpecification"]["public.filename-extension"]]
        assert "public.plain-text" in declaration["UTTypeConformsTo"]
        if platform == "iOS":
            assert any(declaration["UTTypeIdentifier"] in doc["LSItemContentTypes"]
                       and doc["LSHandlerRank"] == "Alternate" for doc in info["CFBundleDocumentTypes"])
    with zipfile.ZipFile(root / "export.zip") as archive:
        assert {name: archive.read(name) for name in archive.namelist()} == profiles
        assert all(entry.external_attr >> 16 & 0o777 == 0o600 for entry in archive.infolist())
    for ext, (_, decode) in codecs.items():
        with tarfile.open(fileobj=io.BytesIO(decode((root / ("export." + ext)).read_bytes())), mode="r:") as archive:
            assert {entry.name: archive.extractfile(entry).read() for entry in archive} == profiles
            assert all(entry.mode == 0o600 and entry.isreg() for entry in archive.getmembers())
    print("Independently generated and decoded all six formats, including UTF-8 names and private entry modes.")


if __name__ == "__main__":
    {"prepare": prepare, "verify": verify}[sys.argv[1]]()
