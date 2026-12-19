#!/usr/bin/env python3
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "TWIN" / "Services" / "TWINPlaybackSource.m"
TEST = ROOT / "scripts" / "test-playback-source.m"


def main() -> int:
    if platform.system() != "Darwin":
        print("SKIP: TWINPlaybackSource behavioral tests require macOS Foundation.")
        return 0
    if not shutil.which("xcrun"):
        raise SystemExit("xcrun is required to compile the TWINPlaybackSource tests.")

    with tempfile.TemporaryDirectory(prefix="twin-source-tests-") as directory:
        binary = Path(directory) / "twin-playback-source-tests"
        command = [
            "xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra",
            "-framework", "Foundation",
            str(SOURCE), str(TEST), "-o", str(binary),
        ]
        subprocess.run(command, cwd=ROOT, check=True)
        subprocess.run([str(binary)], cwd=ROOT, check=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
