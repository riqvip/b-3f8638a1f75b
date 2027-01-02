"""Validate the actual device package, not just the zip extension."""
import json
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
    share = plistlib.loads(archive.read("Payload/Resonance.app/PlugIns/ResonanceShare.appex/Info.plist"))
    assert share["CFBundleIdentifier"] == "com.riqvip.resonance.share", share
    assert share["CFBundleVersion"] == info["CFBundleVersion"], "iOS refuses an extension of another version"
    widgets = plistlib.loads(archive.read("Payload/Resonance.app/PlugIns/ResonanceWidgets.appex/Info.plist"))
    assert widgets["CFBundleIdentifier"] == "com.riqvip.resonance.widgets", widgets
    assert widgets["CFBundleVersion"] == info["CFBundleVersion"], "iOS refuses an extension of another version"
    # Without it the Shortcuts app doesn't know a single one of Resonance's actions.
    actions = json.loads(archive.read("Payload/Resonance.app/Metadata.appintents/extract.actionsdata"))["actions"]
    assert "PlayMusicAction" in actions, sorted(actions)
    for name in ("SiriPlayAction", "SiriAddToPlaylistAction", "SiriLikeAction", "SiriStationAction"):
        assert name in actions, (name, sorted(actions))
    print("Shortcuts actions:", ", ".join(sorted(actions)))
    print(f"Verified device IPA: {info['CFBundleIdentifier']} {info['CFBundleShortVersionString']} ({info['CFBundleVersion']})")
    print(f"Minimum iOS: {info['MinimumOSVersion']}; SDK: {info.get('DTSDKName')}; Xcode: {info.get('DTXcode')}")
