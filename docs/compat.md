# Compatibility

Status for the 2026 season (Game Tools 26.0.0). **Verified** means a test was run and its
result observed.

## On a real robot (team 190, roboRIO over Ethernet, static `10.1.90.2`)

| Item | Result |
| --- | --- |
| Official NI Driver Station in the `frc-windows` VM, passt networking | ✅ connects (Communications + Robot Code), enables |
| Phoenix Tuner X in the VM | ✅ finds and talks to the robot's CAN devices |
| Phoenix Tuner X over libvirt NAT (before passt) | ✅ |
| Official DS over libvirt NAT | ❌ the robot sends status (UDP 1150) back to the host, so NAT drops it. That's why passt forwards the DS ports |
| roboRIO USB-B link from the host | ❌ open. The roboRIO (3923:762f) offers only CDC-EEM; `cdc_eem` binds, and the roboRIO sends packets but answers nothing from the laptop (no DHCP, no ARP for `172.22.11.2`). Use Ethernet |

## Unattended VM install

Tested end to end with Windows 11 25H2 (`Win11_25H2_English_x64_v2.iso`), the generated
provisioning disc and the 2026 Game Tools ISO, with nobody touching the VM:

| Step | Result |
| --- | --- |
| Boot from CD (Enter sent at "Press any key") | ✅ |
| Wipe and partition the disk, Windows 11 Pro, generic key, TPM/Secure Boot checks bypassed | ✅ |
| OOBE skipped, auto-logon as `frc` | ✅ desktop ~15 min after boot |
| First logon: `winget install 9NVV4PWDW27Z` (msstore) | ✅ Phoenix Tuner X 2026.4.1.0 |
| First logon: NI Game Tools from the attached ISO | ✅ FRC Driver Station and roboRIO Imaging Tool installed |
| Power off at the end ("install finished" signal) | ⚠️ simulated in the NixOS VM test; not yet run with real Windows (the tested run predates this step and rebooted instead) |
| Reinstall on rebuild when the install settings change | ✅ ran headless after a switch on the real laptop |

The NixOS VM test (`nix flake check`) covers:
- the firewall, mDNS and USB-link settings;
- the fingerprint file;
- the passt domain definition;
- reprovisioning on the first boot, not on unchanged settings, again on changed settings;
- waiting for the power-off.

## Not tested

- The roboRIO Imaging Tool in the VM (roboRIO 1 USB imaging).
- FMS.
- Joysticks through SPICE USB redirection, beyond basic use.
- `frc-flash-roborio2` on a real card. Its safety checks (rejects partitions, mounted
  disks and non-devices) are tested.

## Known quirks

- Only one Driver Station can receive robot packets on the host at a time. While the VM
  runs, passt holds UDP 1150/1160 and TCP 1750.
- `frc-windows` hides a harmless spice-gtk assertion (`auto_usbredir_reqs > 0`) that
  appears whenever the viewer window gains or loses focus.
- Windows stays unactivated (watermark).

## Why the Android and Wine routes were dropped

- **Phoenix Tuner X for Android** (Play package `com.ctre.phoenix_tuner`) ships its .NET
  code only for `arm64-v8a` (all 255 native libraries in APKPure's XAPK), so it can't run
  in Waydroid on an x86_64 laptop without proprietary ARM translation.
- **The NI DS under Wine** works. NI's MSIs were installed with Wine's `msiexec`, and .NET
  4.8 needed .NET 4.0 first, a Windows 7 prefix and native `mscoree`. It drove a real robot.
  It was dropped in favour of the VM, which also runs Tuner X. That code is in commit
  `a760d75`.
