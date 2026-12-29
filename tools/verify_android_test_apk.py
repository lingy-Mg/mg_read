"""Check the built APK identity before any Android test runner installs it."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess


def _aapt2() -> str:
    for variable in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        root = os.environ.get(variable)
        if not root:
            continue
        tool = "aapt2.exe" if os.name == "nt" else "aapt2"
        candidates = list((Path(root) / "build-tools").glob(f"*/{tool}"))
        if candidates:
            return str(max(candidates, key=lambda path: tuple(map(int, re.findall(r"\d+", path.parent.name)))))
    on_path = shutil.which("aapt2")
    if not on_path:
        raise FileNotFoundError("Set ANDROID_HOME or install Android SDK build-tools with aapt2 on PATH")
    return on_path


def verify_test_apk(apk: Path, expected: str) -> None:
    if not re.fullmatch(r"com\.mgread\.mg_read\.[A-Za-z][A-Za-z0-9_]*", expected):
        raise ValueError(f"An isolated MgRead test package is required, got {expected!r}")
    badging = subprocess.check_output([_aapt2(), "dump", "badging", apk], encoding="utf-8", errors="replace")
    packages = re.findall(r"^package: name='([^']+)'", badging, re.MULTILINE)
    if packages != [expected]:
        raise ValueError(f"Refusing to install {apk}: expected {expected!r}, found {packages!r}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("expected")
    args = parser.parse_args()
    verify_test_apk(args.apk, args.expected)
