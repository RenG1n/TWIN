#!/usr/bin/env python3
"""Prepare TWIN's app icon asset catalog.

The archive retains the earlier Frame icon as an alternate. The primary Star
icon is supplied as a separate, opaque RGB PNG so transparent corners cannot
create a dark outline when iOS applies its own home-screen icon mask. The script
uses macOS sips when available to generate 1024x1024 marketing variants.
"""
from __future__ import annotations

import base64
import io
import json
import struct
import shutil
import subprocess
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ASSET_CATALOG = ROOT / "TWIN" / "Assets.xcassets"
CUSTOM_STAR_ICON = ROOT / "assets" / "TWINIconStar-2x.png"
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

    # Preserve the original Star and Frame variants. The new purple star is a
    # third selectable alternate icon, never a replacement for the original Star.
    if CUSTOM_STAR_ICON.is_file():
        purple_star_data = CUSTOM_STAR_ICON.read_bytes()
        validate_png(purple_star_data, (120, 120))
        if purple_star_data[25] not in (0, 2, 3) or b"tRNS" in purple_star_data:
            raise ValueError("The third TWIN icon must be an opaque PNG without an alpha channel.")
        decoded["TWINIconPurpleStar-2x.png"] = purple_star_data

    ASSET_CATALOG.mkdir(parents=True, exist_ok=True)
    write_json(ASSET_CATALOG / "Contents.json", {"info": {"author": "xcode", "version": 1}})

    for variant, source_name, preview_name in (
        ("AppIconStar", "TWINIconStar-2x.png", "TWINIconStarPreview"),
        ("AppIconFrame", "TWINIconFrame-2x.png", "TWINIconFramePreview"),
        ("AppIconPurpleStar", "TWINIconPurpleStar-2x.png", "TWINIconPurpleStarPreview"),
    ):
        icon_dir = ASSET_CATALOG / f"{variant}.appiconset"
        icon_dir.mkdir(parents=True, exist_ok=True)
        source_path = icon_dir / source_name
        source_path.write_bytes(decoded[source_name])
        icon_images = [{
            "filename": source_name,
            "idiom": "iphone",
            "scale": "2x",
            "size": "60x60"
        }]

        # A marketing icon is not used by the iPhone 6 home screen, but it
        # removes Xcode's missing-1024px warning and prepares the asset set
        # for a future App Store build. Keep the original device icon intact.
        sips = shutil.which("sips")
        if sips:
            marketing_name = source_name.replace("-2x.png", "-AppStore.png")
            marketing_path = icon_dir / marketing_name
            subprocess.run(
                [sips, "-z", "1024", "1024", str(source_path), "--out", str(marketing_path)],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
                text=True
            )
            validate_png(marketing_path.read_bytes(), (1024, 1024))
            icon_images.append({
                "filename": marketing_name,
                "idiom": "ios-marketing",
                "scale": "1x",
                "size": "1024x1024"
            })

        write_json(icon_dir / "Contents.json", {
            "images": icon_images,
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

    print("Prepared the original Star and Frame icons plus the new third Purple Star variant, marketing variants when supported, and settings previews.")


if __name__ == "__main__":
    main()
