#!/usr/bin/env python3
"""Prepare TWIN's app icon asset catalog from its compact source archive.

The icon source archive contains 120x120 RGBA PNGs: the native 2x app-icon size
for the project's iPhone 6 target. This script uses only the Python standard
library so it also works on a clean macOS Xcode runner.
"""
from __future__ import annotations

import base64
import io
import json
import struct
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ASSET_CATALOG = ROOT / "TWIN" / "Assets.xcassets"
ARCHIVE_B64 = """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"""

EXPECTED = {
    "TWINIconStar-2x.png": (120, 120),
    "TWINIconFrame-2x.png": (120, 120),
}


def write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")


def validate_png(data: bytes, expected_size: tuple[int, int]) -> None:
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("An icon asset is not a valid PNG file.")
    width, height = struct.unpack(">II", data[16:24])
    if (width, height) != expected_size:
        raise ValueError(f"Expected {expected_size[0]}x{expected_size[1]} PNG, got {width}x{height}.")


def main() -> None:
    archive_data = base64.b64decode(ARCHIVE_B64, validate=True)
    with zipfile.ZipFile(io.BytesIO(archive_data)) as archive:
        actual = set(archive.namelist())
        if actual != set(EXPECTED):
            raise ValueError("Icon archive contents do not match the expected files.")

        decoded: dict[str, bytes] = {}
        for name, dimensions in EXPECTED.items():
            data = archive.read(name)
            validate_png(data, dimensions)
            decoded[name] = data

    ASSET_CATALOG.mkdir(parents=True, exist_ok=True)
    write_json(ASSET_CATALOG / "Contents.json", {"info": {"author": "xcode", "version": 1}})

    for variant, source_name, preview_name in (
        ("AppIconStar", "TWINIconStar-2x.png", "TWINIconStarPreview"),
        ("AppIconFrame", "TWINIconFrame-2x.png", "TWINIconFramePreview"),
    ):
        icon_dir = ASSET_CATALOG / f"{variant}.appiconset"
        icon_dir.mkdir(parents=True, exist_ok=True)
        (icon_dir / source_name).write_bytes(decoded[source_name])
        write_json(icon_dir / "Contents.json", {
            "images": [{
                "filename": source_name,
                "idiom": "iphone",
                "scale": "2x",
                "size": "60x60"
            }],
            "info": {"author": "xcode", "version": 1}
        })

        preview_dir = ASSET_CATALOG / f"{preview_name}.imageset"
        preview_dir.mkdir(parents=True, exist_ok=True)
        preview_file = f"{preview_name}.png"
        (preview_dir / preview_file).write_bytes(decoded[source_name])
        write_json(preview_dir / "Contents.json", {
            "images": [{
                "filename": preview_file,
                "idiom": "universal",
                "scale": "2x"
            }],
            "info": {"author": "xcode", "version": 1}
        })

    print("Prepared two TWIN app icons and their settings previews.")


if __name__ == "__main__":
    main()
