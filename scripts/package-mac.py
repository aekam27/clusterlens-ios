#!/usr/bin/env python3
"""Build, sign and verify the standalone Apple silicon preview."""

import argparse
from hashlib import sha256
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PRODUCT = "com.aekam.ClusterLens.portable"


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def verify(app):
    executable = app / "Contents/MacOS/ClusterLens"
    run("codesign", "--verify", "--deep", "--strict", app)
    if list(app.rglob("*.provisionprofile")) or list(app.rglob("*.mobileprovision")):
        raise RuntimeError("Personal provisioning profile in public app")
    if b"/Users/" in executable.read_bytes() or os.fsencode(ROOT) in executable.read_bytes():
        raise RuntimeError("Local build paths in release executable")
    if (app / "Contents/Resources/cacert.pem").read_bytes() != (ROOT / "ios/ClusterLens/Resources/cacert.pem").read_bytes():
        raise RuntimeError("Expected the production CA bundle")
    run(executable, "--self-test")


def build_app(app, derived):
    run("xcodebuild", "-quiet", "-project", "ios/ClusterLens.xcodeproj", "-scheme", "ClusterLens",
        "-configuration", "Release", "-destination", "platform=macOS,variant=Mac Catalyst,arch=arm64",
        "-derivedDataPath", derived, "-jobs", "3", "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES",
        "CODE_SIGNING_ALLOWED=NO", f"PRODUCT_BUNDLE_IDENTIFIER={PRODUCT}",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) CLUSTERLENS_PORTABLE", "build")
    built = derived / "Build/Products/Release-maccatalyst/ClusterLens.app"
    info = plistlib.loads((built / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != PRODUCT:
        raise RuntimeError("Unexpected public bundle identifier")
    run("ditto", "--norsrc", "--noextattr", "--noacl", built, app)
    resources = app / "Contents/Resources"
    run("ditto", ROOT / "ios/Vendor/Licenses", resources / "Licenses")
    run("ditto", ROOT / "THIRD_PARTY_NOTICES.md", resources / "THIRD_PARTY_NOTICES.md")
    run("xcrun", "strip", "-S", "-x", app / "Contents/MacOS/ClusterLens")
    # Preserve sandboxing. The portable app has no team's Keychain group.
    policy = plistlib.loads((ROOT / "ios/ClusterLensMac.entitlements").read_bytes())
    policy.pop("keychain-access-groups")
    entitlements = app.parent.parent / "portable.plist"
    entitlements.write_bytes(plistlib.dumps(policy))
    sign = ["codesign", "--force", "--sign", "-", "--timestamp=none"]
    run(*sign, app / "Contents/Frameworks/OpenSSL.framework")
    run(*sign, "--entitlements", entitlements, app)
    verify(app)
    return info["CFBundleShortVersionString"]


def package(destination, derived, check_only):
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="clusterlens-", dir=destination) as temp:
        root = Path(temp)
        stage = root / "stage"
        stage.mkdir()
        app = stage / "ClusterLens.app"
        version = build_app(app, derived)
        if check_only:
            return
        name = f"ClusterLens-{version}-macOS-arm64.dmg"
        (stage / "Applications").symlink_to("/Applications")
        dmg = root / name
        run("hdiutil", "create", "-volname", "ClusterLens " + version, "-srcfolder", stage,
            "-fs", "HFS+", "-format", "UDZO", dmg)
        run("hdiutil", "verify", dmg)
        mount = root / "volume"
        mount.mkdir()
        run("hdiutil", "attach", "-nobrowse", "-readonly", "-mountpoint", mount, dmg)
        copy = root / "installed/ClusterLens.app"
        try:
            run("ditto", mount / "ClusterLens.app", copy)
        finally:
            run("hdiutil", "detach", mount)
        verify(copy)
        digest = sha256(dmg.read_bytes()).hexdigest()
        os.replace(dmg, destination / name)
        (destination / (name + ".sha256")).write_text(f"{digest}  {name}\n")
        print(destination / name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", nargs="?", type=Path, default=ROOT / ".native-build/dist")
    parser.add_argument("--derived", type=Path, default=ROOT / ".native-build/portable")
    parser.add_argument("--check-only", action="store_true", help="Test the signed app without creating a DMG")
    args = parser.parse_args()
    package(args.destination.resolve(), args.derived.resolve(), args.check_only)
