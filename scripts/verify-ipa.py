#!/usr/bin/env python3
"""Verify the structure and critical contents of a packaged TWIN IPA."""
from __future__ import annotations

import argparse
import plistlib
import zipfile
from pathlib import Path

APP_ROOT = "Payload/TWIN.app/"
INFO_PATH = APP_ROOT + "Info.plist"

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path, help="Path to TWIN-unsigned.ipa")
    args = parser.parse_args()

    ipa = args.ipa
    if not ipa.is_file() or ipa.stat().st_size == 0:
        raise SystemExit(f"FAIL: IPA does not exist or is empty: {ipa}")

    try:
        with zipfile.ZipFile(ipa, "r") as archive:
            corrupt_member = archive.testzip()
            if corrupt_member:
                raise SystemExit(f"FAIL: corrupted IPA member: {corrupt_member}")

            names = set(archive.namelist())
            required = {
                INFO_PATH,
                APP_ROOT + "TWIN",
                APP_ROOT + "Assets.car",
            }
            missing = sorted(required - names)
            if missing:
                raise SystemExit("FAIL: IPA is missing required app files: " + ", ".join(missing))

            info = plistlib.loads(archive.read(INFO_PATH))
    except zipfile.BadZipFile as error:
        raise SystemExit(f"FAIL: invalid IPA ZIP archive: {error}") from error

    require(info.get("CFBundleIdentifier") == "com.rengin.twin",
            "built app bundle identifier must be com.rengin.twin")
    executable = info.get("CFBundleExecutable")
    require(isinstance(executable, str) and executable == "TWIN",
            "built app executable must be TWIN")
    require(bool(info.get("CFBundleShortVersionString")),
            "built app version is missing")
    require(bool(info.get("CFBundleVersion")),
            "built app build number is missing")

    icons = info.get("CFBundleIcons", {})
    require(bool(icons.get("CFBundlePrimaryIcon")),
            "primary app icon is missing from built Info.plist")
    alternates = icons.get("CFBundleAlternateIcons", {})
    require("AppIconFrame" in alternates,
            "alternate AppIconFrame is missing from built Info.plist")
    require("AppIconPurpleStar" in alternates,
            "alternate AppIconPurpleStar is missing from built Info.plist")

    print(
        "PASS: IPA ZIP integrity, app Info.plist, executable, Assets.car, "
        "bundle identity, version, primary icon, both alternate icons, and Assets.car verified."
    )

def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(f"FAIL: {message}")

if __name__ == "__main__":
    main()
