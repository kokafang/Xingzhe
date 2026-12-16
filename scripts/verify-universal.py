#!/usr/bin/env python3
"""Check the actual Mach-O slices, including the executables inside Sparkle."""
from pathlib import Path
import plistlib
import re
import subprocess
import sys

contents = Path(sys.argv[1]) / "Contents"
frameworks = contents / "Frameworks"
app = contents / "MacOS/Awake"
modern = contents / "Library/HelperTools/AwakeHelper"
legacy = contents / "Library/LaunchServices/local.xingzhe.awake.legacy"
sparkle = frameworks / "Sparkle.framework/Versions/B"


def version(value):
    parts = tuple(map(int, value.split(".")))
    return parts + (0,) * (3 - len(parts))


def check_binary(path, targets, exact=False):
    subprocess.run(["xcrun", "lipo", path, "-verify_arch", *targets], check=True)
    for arch, target in targets.items():
        commands = subprocess.check_output(["xcrun", "otool", "-arch", arch, "-l", path], text=True)
        # Intel binaries built for 10.13 use LC_VERSION_MIN_MACOSX instead of LC_BUILD_VERSION.
        match = re.search(r"cmd LC_VERSION_MIN_MACOSX\s+cmdsize \d+\s+version ([\d.]+)|\bminos ([\d.]+)", commands)
        if not match:
            sys.exit(f"Missing deployment target for {path} ({arch})")
        minimum = version(match.group(1) or match.group(2))
        if minimum > target or (exact and minimum != target):
            sys.exit(f"Incompatible deployment target for {path} ({arch}): {minimum}, expected {target}")
        if path == legacy and not all(f"sectname {name}" in commands for name in ("__info_plist", "__launchd_plist")):
            sys.exit(f"Missing embedded legacy helper plist ({arch})")
        if path in (modern, legacy) and "@executable_path/../Frameworks" in commands:
            sys.exit(f"Helper must use the system Swift runtime: {path} ({arch})")
        if path == app and arch == "x86_64" and target < (10, 14, 4):
            rpaths = re.findall(r"\bpath (\S+) \(offset", commands)
            if rpaths[:2] != ["/usr/lib/swift", "@executable_path/../Frameworks"]:
                sys.exit(f"Expected system Swift before bundled Swift, got {rpaths}")
            if not (frameworks / "libswiftCore.dylib").is_file():
                sys.exit("The Intel app needs the bundled Swift runtime")


info = plistlib.loads((contents / "Info.plist").read_bytes())
minimum = version(info["LSMinimumSystemVersion"])
targets = {"x86_64": minimum, "arm64": max(minimum, (11, 0, 0))}
if {k: version(v) for k, v in info["LSMinimumSystemVersionByArchitecture"].items()} != targets:
    sys.exit("Per-architecture minimum OS versions disagree with the app deployment targets")
check_binary(app, targets, exact=True)
check_binary(modern, dict.fromkeys(targets, (13, 0, 0)), exact=True)
check_binary(legacy, dict.fromkeys(targets, (11, 0, 0)), exact=True)
# The linker copies both plists verbatim into each legacy helper slice.
resources = Path(__file__).resolve().parent.parent / "Resources"
legacy_info = (resources / "LegacyInfo.plist").read_bytes()
legacy_bytes = legacy.read_bytes()
for data in (legacy_info, (resources / "LegacyLaunchd.plist").read_bytes()):
    if legacy_bytes.count(data) != len(targets):
        sys.exit("Expected the current legacy service plists in both slices")
helper_info = plistlib.loads(legacy_info)
for key in ("CFBundleVersion", "CFBundleShortVersionString"):
    if helper_info[key] != info[key]:
        sys.exit(f"Update {key} in Resources/LegacyInfo.plist to match the app")
for path in ("Sparkle", "Autoupdate", "Updater.app/Contents/MacOS/Updater",
             "XPCServices/Installer.xpc/Contents/MacOS/Installer",
             "XPCServices/Downloader.xpc/Contents/MacOS/Downloader"):
    check_binary(sparkle / path, targets)
runtime = subprocess.check_output(["xcrun", "swift-stdlib-tool", "--print", "--platform", "macosx",
                                   "--scan-executable", app], text=True)
for library in runtime.splitlines():
    if not (frameworks / Path(library).name).is_file():
        sys.exit(f"Missing Swift library: {Path(library).name}")
for library in frameworks.glob("libswift*.dylib"):
    check_binary(library, {"x86_64": minimum})
print("PASS: universal app, helper services, Sparkle, and Intel Swift runtime")
