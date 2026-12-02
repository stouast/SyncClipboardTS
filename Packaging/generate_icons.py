#!/usr/bin/env python3
"""Generate clean 1024x1024 AppIcon Asset Catalog using pure Python standard library."""

import json
import math
import os
import struct
import zlib


def make_png(width: int, height: int) -> bytes:
    rows = []
    cx, cy = width * 0.5, height * 0.5
    for y in range(height):
        row = bytearray([0])  # Filter type 0 (None)
        ny = y / float(height - 1)
        for x in range(width):
            nx = x / float(width - 1)
            # Deep teal-to-emerald gradient background
            r = int(14 + 26 * nx + 10 * (1.0 - ny))
            g = int(116 + 78 * (1.0 - ny) + 20 * nx)
            b = int(144 + 65 * ny)

            # Clipboard card in center
            in_board = (0.26 <= nx <= 0.74) and (0.22 <= ny <= 0.78)
            in_clip = (0.39 <= nx <= 0.61) and (0.16 <= ny <= 0.27)
            if in_board or in_clip:
                r, g, b = 246, 251, 250

            # Decorative lines inside clipboard
            if (0.35 <= nx <= 0.65) and (
                (0.38 <= ny <= 0.42) or (0.49 <= ny <= 0.53) or (0.60 <= ny <= 0.64)
            ):
                r, g, b = 34, 166, 153

            # Breathing green dot badge at bottom-left of clipboard
            dx = (x - width * 0.31) / float(width)
            dy = (y - height * 0.73) / float(height)
            dist = math.sqrt(dx * dx + dy * dy)
            if dist <= 0.075:
                r, g, b = 48, 209, 88
            elif dist <= 0.092:
                r, g, b = 255, 255, 255

            row.extend((max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b))))
        rows.append(bytes(row))

    raw_data = b"".join(rows)

    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack("!I", len(data))
            + tag
            + data
            + struct.pack("!I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    ihdr = struct.pack("!IIBBBBB", width, height, 8, 2, 0, 0, 0)
    idat = zlib.compress(raw_data, level=6)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")


def main() -> None:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    xcassets_dir = os.path.join(root, "SyncClipboardApp", "Assets.xcassets")
    appicon_dir = os.path.join(xcassets_dir, "AppIcon.appiconset")
    os.makedirs(appicon_dir, exist_ok=True)

    with open(os.path.join(xcassets_dir, "Contents.json"), "w", encoding="utf-8") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)

    icon_path = os.path.join(appicon_dir, "Icon-1024.png")
    with open(icon_path, "wb") as f:
        f.write(make_png(1024, 1024))

    contents = {
        "images": [
            {
                "filename": "Icon-1024.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            }
        ],
        "info": {"author": "xcode", "version": 1},
    }
    with open(os.path.join(appicon_dir, "Contents.json"), "w", encoding="utf-8") as f:
        json.dump(contents, f, indent=2)

    print(f"Generated {icon_path}")


if __name__ == "__main__":
    main()
