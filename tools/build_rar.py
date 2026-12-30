"""Build the statically linked RAR reader from the pinned libarchive checkout."""
import argparse
from pathlib import Path
import subprocess


def build(source, output, ios):
    flags = [
        "-DBUILD_SHARED_LIBS=OFF", "-DCMAKE_BUILD_TYPE=MinSizeRel",
        "-DCMAKE_C_VISIBILITY_PRESET=hidden", "-DPOSIX_REGEX_LIB=LIBC",
    ]
    for option in ("TAR", "CPIO", "CAT", "UNZIP", "TEST", "INSTALL", "ACL", "XATTR",
                   "OPENSSL", "MBEDTLS", "NETTLE", "MD", "LIBB2", "LZ4", "LZO", "LZMA", "ZSTD",
                   "ZLIB", "BZip2", "LIBXML2", "BSDXML", "EXPAT", "WIN32_XMLLITE", "PCREPOSIX",
                   "PCRE2POSIX", "LIBGCC", "CNG"):
        flags.append(f"-DENABLE_{option}=OFF")
    if ios:
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
        flags += ["-DCMAKE_SYSTEM_NAME=iOS", f"-DCMAKE_OSX_SYSROOT={sdk}",
                  "-DCMAKE_OSX_ARCHITECTURES=arm64", "-DCMAKE_OSX_DEPLOYMENT_TARGET=14.0",
                  f"-DCMAKE_FIND_ROOT_PATH={sdk}", "-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY",
                  "-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY", "-DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY"]
    subprocess.run(["cmake", "-S", str(source), "-B", str(output), *flags], check=True)
    subprocess.run(["cmake", "--build", str(output), "--target", "archive_static", "--parallel"], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--ios", action="store_true")
    args = parser.parse_args()
    build(args.source.resolve(), args.output.resolve(), args.ios)
