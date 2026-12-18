"""Offline check that the packaging script ignores legacy relay configuration.

The build no longer compiles any user configuration: given the legacy
RELAY_HOST/RELAY_PORT/RELAY_TLS/RELAY_ADMIN_URL/RELAY_WS_URL values in the
environment it must not generate or reference build/relay-config/RelayConfig.swift,
must not echo the synthetic addresses or paths, and the recorded compile list
must contain the runtime settings sources instead. A fake xcrun captures the
compile arguments; the fake packaging steps must all succeed.
"""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    (root / "macos").mkdir()
    (root / "build").mkdir()
    script = root / "macos/build.sh"
    shutil.copyfile("macos/build.sh", script)
    # Enough sources for the script to reach its compile step in isolation.
    shutil.copyfile("macos/Info.plist", root / "macos/Info.plist")
    shutil.copyfile("macos/AppIcon.icns", root / "macos/AppIcon.icns")
    for source in Path("macos").glob("*.swift"):
        shutil.copyfile(source, root / "macos" / source.name)
    # Fake toolchain: plutil, codesign and file succeed silently; xcrun records
    # every argument line so the source list can be inspected offline.
    log = root / "xcrun.log"
    for name, body in [
        ("plutil", "#!/bin/sh\nexit 0\n"),
        ("codesign", "#!/bin/sh\nexit 0\n"),
        ("file", "#!/bin/sh\nexit 0\n"),
        ("xcrun", "#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"" + str(log) + "\"\nexit 0\n"),
    ]:
        stub = root / name
        stub.write_text(body)
        stub.chmod(0o700)
    legacy = {
        "RELAY_HOST": "synth-host.invalid",
        "RELAY_PORT": "41234",
        "RELAY_TLS": "true",
        "RELAY_ADMIN_URL": "https://synth-admin.invalid/synth-owner/",
        "RELAY_WS_URL": "wss://synth-ws.invalid/synth-tunnel/",
    }
    env = {k: v for k, v in os.environ.items() if k == "LANG" or k.startswith("LC_")}
    env.update(PATH=str(root) + os.pathsep + os.environ["PATH"], **legacy)
    run = subprocess.run(["sh", script], env=env, capture_output=True, text=True, timeout=10)
    assert run.returncode == 0, run.stderr
    contents = root / "build/NPS Management.app/Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    icon = (contents / "Resources" / info["CFBundleIconFile"]).read_bytes()
    assert icon.startswith(b"icns") and icon == Path("macos/AppIcon.icns").read_bytes()
    arguments = log.read_text() if log.exists() else ""
    output = run.stdout + run.stderr + arguments
    # No legacy environment value, address or path leaks anywhere, and the
    # generated configuration file is neither written nor referenced.
    for marker in [value for value in legacy.values() if value != "true"] + ["RelayConfig.swift"]:
        assert marker not in output, f"legacy relay configuration leaked: {marker}"
    assert not (root / "build/relay-config/RelayConfig.swift").exists(), \
        "packaging must not generate build/relay-config/RelayConfig.swift"
    # The compile list carries the runtime settings sources instead.
    assert "macos/AppSettings.swift" in arguments, "compile list must include macos/AppSettings.swift"
    assert "macos/SettingsWindow.swift" in arguments, "compile list must include macos/SettingsWindow.swift"
print("PASS: packaging ignores legacy RELAY_* injection and compiles no user config")
