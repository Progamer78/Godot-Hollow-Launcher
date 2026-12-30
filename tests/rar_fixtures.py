"""Create small, stored RAR4 and RAR5 archives for the real game import path."""
from pathlib import Path
from struct import pack
from zlib import crc32


def rar4(files):
    def header(kind, flags, payload=b""):
        body = pack("<BHH", kind, flags, 7 + len(payload)) + payload
        return pack("<H", crc32(body) & 0xffff) + body

    result = bytearray(b"Rar!\x1a\x07\x00" + header(0x73, 0, bytes(6)))
    for name, data in files:
        path = name.encode("ascii")
        fields = pack("<IIBIIBBHI", len(data), len(data), 2, crc32(data), 0x5a210000, 20, 0x30, len(path), 0x20)
        result.extend(header(0x74, 0x8000, fields + path) + data)
    return bytes(result) + header(0x7b, 0)


def rar5(files):
    def vint(value):
        result = bytearray()
        while value >= 128:
            result.append((value & 127) | 128)
            value >>= 7
        return bytes(result) + bytes([value])

    def header(payload):
        body = vint(len(payload)) + payload
        return pack("<I", crc32(body)) + body

    result = bytearray(b"Rar!\x1a\x07\x01\x00" + header(bytes([1, 0, 0])))
    for name, data in files:
        path = name.encode("utf-8")
        fields = bytes([2, 2]) + vint(len(data)) + bytes([4]) + vint(len(data)) + bytes([0x20])
        fields += pack("<I", crc32(data)) + bytes([0, 0]) + vint(len(path))
        result.extend(header(fields + path) + data)
    return bytes(result) + header(bytes([5, 0, 0]))


if __name__ == "__main__":
    original = Path("build/proof/movement.pck").read_bytes()
    output = Path("build/archive-tests")
    files = [("Game/Maps/level.txt", b"companion"), ("Game/ignored.exe", b"unused")]
    (output / "standalone-rar4.rar").write_bytes(rar4([("Game/Main.pck", original), *files]))
    executable = b"Test executable header" + original + pack("<Q", len(original)) + b"GDPC"
    (output / "embedded-rar5.rar").write_bytes(rar5([("Game/Main.exe", executable), files[0], ("Game/ignored.so", b"unused")]))
    (output / "unsafe-rar5.rar").write_bytes(rar5([("Game/Main.pck", original), ("Game/../outside.txt", b"must not be written")]))
