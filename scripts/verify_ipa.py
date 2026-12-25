"""Validate the actual device package, not just the zip extension."""
import plistlib
import struct
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    info = plistlib.loads(archive.read("Payload/Resonance.app/Info.plist"))
    assert info["CFBundleIdentifier"] == "com.riqvip.resonance", info
    assert info["CFBundleExecutable"] == "Resonance"
    assert info["CFBundleSupportedPlatforms"] == ["iPhoneOS"]
    assert "audio" in info.get("UIBackgroundModes", []), "Background audio must be on"
    executable = archive.read("Payload/Resonance.app/Resonance")
    assert executable[:4] == bytes.fromhex("cffaedfe"), "Expected Mach-O arm64 device binary"
    assert struct.unpack_from("<I", executable, 4)[0] == 0x0100000C, "Expected arm64"
    print(f"Verified device IPA: {info['CFBundleIdentifier']} {info['CFBundleShortVersionString']} ({info['CFBundleVersion']})")
    print(f"Minimum iOS: {info['MinimumOSVersion']}; SDK: {info.get('DTSDKName')}; Xcode: {info.get('DTXcode')}")
