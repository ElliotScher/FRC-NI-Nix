# Compatibility

Status of each tool per season. **Verified** means a test was run and its result observed.
Everything else is marked as untested.

Test environment: NixOS (x86_64), nixpkgs-unstable 2026-11-29, `wineWow64Packages.stable`
11.0 (new WoW64 mode), headless under Xvfb, with an emulated robot (below). No real
roboRIO, radio or joystick was attached.

## 2026 (Game Tools 26.0.0, LabVIEW 2025 runtime)

| Item | Result |
| --- | --- |
| ISO fetch from NI's public server | ✅ verified (`fetchurl`, no login) |
| Sandboxed `nix build` of the prefix + 4 launchers | ✅ verified (~4 min, after the ISO is local) |
| Packaged `frc-driver-station` launcher end to end | ✅ verified: first-run prefix copy, user-profile link, settings persisted in `userdata/`, round trip + Enable/Disable against the fake robot (4315 packets), no `.desktop` files written to `$HOME` |
| Feed read and dependency closure without NIPM | ✅ verified (91 packages; the DS + Utilities closure is ~60) |
| Install via `wine msiexec`, dependency order | ✅ verified. 5 32-bit MSIs return 194; their verbose logs end in success and the products are registered, so this is treated as a warning |
| .NET Framework 4.8 | ✅ verified. Requires .NET 4.0 first, a Windows 7 prefix, and native `mscoree` (see below) |
| Driver Station launches, UI responsive | ✅ verified (mode buttons, tabs, Setup page) |
| DS → robot control packets (UDP 1110, 50 Hz) | ✅ verified: 3292 packets in ~65 s with the team set to `127.0.0.1` |
| Robot → DS status (UDP 1150) | ✅ verified: battery 12.50 V shown; Robot Code light green; mode "Teleoperated" |
| Enable / Disable | ✅ verified: control byte `0x00 → 0x04 → 0x00`; Elapsed Time counts while enabled |
| DS settings persisted (`FRC DS Data Storage.ini`) | ✅ verified (written on clean exit) |
| LabVIEW Dashboard auto-launched by the DS | ✅ verified (Drive tab renders: joysticks, gyro, motors) |
| Joysticks | ⚠️ untested (no controller in Xvfb). Wine `winebus` and hidraw udev rules are in place |
| Real roboRIO over Ethernet (team 190, static `10.1.90.2`, laptop `10.1.90.5` via a USB Ethernet adapter) | ✅ verified on hardware: DS connects, match logs written |
| Real roboRIO over USB-B | ❌ open. The 2026-imaged roboRIO (3923:762f) offers a single CDC-EEM configuration (`cdc_eem` binds correctly). It sends periodic ~360-byte packets, but answers nothing from the laptop: no DHCP, no ARP for `172.22.11.2`, no IPv6 link-local. Next step: `tcpdump` on the link (needs root) to see the roboRIO's real address and framing. Use Ethernet meanwhile |
| TCP 1740 (joystick descriptors, robot console messages) | ⚠️ untested (the fake robot only speaks UDP) |
| FMS | ❌ not a goal. Use the Windows VM or real Windows at events |
| DS Log Viewer | ⚠️ installed, not exercised |
| roboRIO Imaging Tool (Wine) | ⚠️ installed, not exercised. Likely needs NI System Configuration discovery and USB, so the VM is the expected path for roboRIO 1 |
| roboRIO 2 SD image (native) | ✅ built: `FRC_roboRIO2_2026_v1.2.img` (1 GiB) extracted from the Utilities cabinet |
| `frc-flash-roborio2` safety checks | ✅ verified: rejects non-devices, partitions and mounted disks; image size parsed. Not run against a real card |

## Windows VM (`frc-windows-vm`, unattended install)

Tested end to end with Windows 11 25H2 (`Win11_25H2_English_x64_v2.iso`), the generated
provisioning disc, and the 2026 Game Tools ISO. The run used plain QEMU, headless and
without root, with the same machine type, firmware, disks and NIC as the libvirt domain,
but no TPM. Nobody touched the VM:

| Step | Result |
| --- | --- |
| Boot from CD (Enter sent at "Press any key") | ✅ |
| Disk wipe and partition, Windows 11 Pro selected, generic key, TPM/Secure Boot checks bypassed | ✅ install at 76% after ~5 min |
| OOBE skipped, auto-logon as `frc` | ✅ desktop ~15 min after boot |
| First-logon script: `winget install 9NVV4PWDW27Z` (msstore) | ✅ Phoenix Tuner X 2026.4.1.0 installed |
| First-logon script: NI Game Tools from the attached ISO | ✅ FRC Driver Station and roboRIO Imaging Tool on the desktop, ~7 min |
| Reboot back to the auto-logon desktop | ✅ |
| Phoenix Tuner X launches | ✅ (no robot attached in the test, so it reported "no devices") |

Not yet tested: the libvirt-defined domain itself (with TPM), and Tuner X reaching a real
roboRIO through libvirt's NAT network.

The Android build of Tuner X is ARM64-only (checked in APKPure's XAPK: all 255 native
libraries are under `lib/arm64-v8a`, and APKPure has no x86_64 variant). That's why Tuner
X uses the Windows VM rather than Waydroid on x86_64 laptops.

### Known cosmetic issues

- Some characters in the DS message pane render as boxes (missing glyphs in the default
  Wine fonts).
- One half of the Communications indicator stays red with the emulated robot. That half
  probably reflects a check the fake robot doesn't answer (e.g. TCP 1740 or the radio ping).

## Other seasons

Only 2026 is shipped. During development the same recipe was also run on 2020–2025:
- All six built in the sandbox with no MSI failures. 2020–2023 ship .NET 4.6.2 and
  2024–2025 ship .NET 4.8.
- The 2020 DS passed the fake-robot round trip.

Two findings for anyone re-adding an older season:
- 2022's VC++ runtime package runs `SystemRequirementsError.exe` behind a
  `NOT KB2919355DETECTED="YES"` condition. `nipkg-tools` now treats such `NOT …DETECTED`
  conditions as false and skips that helper by default.
- The 2020 LabVIEW Dashboard opens a "Vision Development Module Licensing Wizard" window
  that has to be closed by hand.

## How the spike went (why the prefix recipe looks the way it does)

1. **The NIPM packages are MSIs, not file trees.** 87 of 91 packages use `Plugin: wininst`.
   Each `.nipkg` holds one or more MSIs plus an optional `instructions` XML listing which
   MSIs to run and which helper executables to call. So `nipkg-tools install` replays that
   with `wine msiexec /i … /qn`. There's no need to capture registry state from a real
   Windows machine.
2. **Wine reported Windows 8.1**, so NI's Windows 10+ launch conditions are set
   explicitly (`winecfg /v win10`).
3. **First launch: UI frozen.** Under it was a hidden modal: ".NET 4.0 is not installed".
4. **wine-mono** satisfies the registry check, but Mono crashes loading
   `NationalInstruments.LabVIEW250.dll` (an assertion in `mono-error.c`).
5. **NI's .NET 4.8 package** exits 0 under Wine but installs nothing in a Windows 10
   prefix. With a Windows 7 prefix it installs, but `mscoree.dll` is still Wine's stub,
   because .NET 4.8 doesn't ship it. The LabVIEW .NET bridge (`DNCInterface250.dll`) then
   fails to load it.
6. **Fix (the winetricks `dotnet48` recipe):** Windows 7 mode → Microsoft's .NET 4.0
   offline installer (provides `mscoree.dll`) → `mscoree=native` → .NET 4.8 →
   Windows 10 mode → NI packages. After this the DS and Dashboard work.

### Emulated robot used for testing

A ~30-line Python script answers DS control packets on UDP 1110 with status packets to
UDP 1150: echoed sequence number, protocol version 1, echoed control byte, trace
`0x30 | mode` (robot code present, roboRIO), battery `12 + 128/256` V. It logs every
change of the control byte. With the DS's team number set to `127.0.0.1` this is enough
for Communications and Robot Code to go green and for Enable/Disable to round-trip. The
script is [`tools/fake-robot.py`](../tools/fake-robot.py).

## Verification on real hardware

Checklist for a season (record the results in this file):

1. `frc-driver-station` starts. Set the team number. The DS connects over USB
   (`172.22.11.2`) and over Ethernet or the radio (mDNS).
2. The Communications and Robot Code lights go green.
3. A joystick shows up in the USB tab with live axes.
4. Enable Teleop drives a motor; Disable and E-stop stop it.
5. Logs appear in `frc-ds-log-viewer`.
6. The dashboard auto-launches.
7. A roboRIO 2 SD card flashed with `frc-flash-roborio2` boots.
8. Tuner X (Windows VM) lists the robot's CAN devices and can blink or configure a Talon FX.
