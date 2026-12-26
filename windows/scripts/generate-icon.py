#!/usr/bin/env python3
"""Convert the shared Luma logo into a multi-resolution ICO on macOS."""
from pathlib import Path
import struct
import subprocess
import tempfile


def main():
    root = Path(__file__).resolve().parents[2]
    source = root / "docs" / "logo.png"
    destination = root / "windows" / "resources" / "luma.ico"
    sizes = (16, 24, 32, 48, 64, 128, 256)
    entries = []
    with tempfile.TemporaryDirectory() as directory:
        for size in sizes:
            path = Path(directory) / f"{size}.ico"
            subprocess.run(
                ["sips", "-z", str(size), str(size), "-s", "format", "ico",
                 str(source), "--out", str(path)],
                check=True, stdout=subprocess.DEVNULL,
            )
            data = path.read_bytes()
            reserved, kind, count = struct.unpack_from("<HHH", data)
            if (reserved, kind, count) != (0, 1, 1):
                raise ValueError(f"Unexpected ICO directory for {size}px")
            fields = struct.unpack_from("<BBBBHHII", data, 6)
            if (fields[0] or 256, fields[1] or 256) != (size, size):
                raise ValueError(f"Unexpected image size in {path}")
            length, offset = fields[-2:]
            entries.append((fields[:-1], data[offset:offset + length]))
    directory = bytearray(struct.pack("<HHH", 0, 1, len(entries)))
    images = bytearray()
    offset = 6 + 16 * len(entries)
    for fields, image in entries:
        directory.extend(struct.pack("<BBBBHHII", *fields, offset + len(images)))
        images.extend(image)
    destination.write_bytes(directory + images)


if __name__ == "__main__":
    main()
