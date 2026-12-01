# FRC-NI-Nix

FRC robot tools on NixOS, for the 2026 roboRIO season:

- **`frc-windows`:** a libvirt Windows VM that installs itself and runs the **official NI
  Driver Station** and **CTRE Phoenix Tuner X**. Its passt networking forwards the DS's
  ports from the host, so the DS and Tuner X both reach the robot. This has been tested on
  a real robot over Ethernet.
- **`frc-flash-roborio2`:** writes the season's roboRIO 2.0 SD image, pulled straight out
  of NI's Game Tools ISO with no Wine and no Windows.
- **Host networking:** the firewall opens the DS ports, mDNS resolves
  `roborio-TEAM-frc.local`, and the roboRIO's USB link gets an address.

NI's Game Tools ISO comes from NI's public download server. Windows you supply yourself;
it isn't redistributable. Nothing from NI or Microsoft is stored in this repo.

See [docs/compat.md](docs/compat.md) for what has been verified.

## Usage

```nix
{
  inputs.frc-ni-nix.url = "github:ElliotScher/FRC-NI-Nix";

  outputs = { nixpkgs, frc-ni-nix, ... }: {
    nixosConfigurations.laptop = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        frc-ni-nix.nixosModules.default
        ({ pkgs, ... }: {
          frc-ni = {
            enable = true;
            vm.users = [ "you" ];
            # Add the ISO to the store once:
            #   nix-store --add-fixed sha256 Win11_25H2_English_x64_v2.iso
            vm.windowsIso = pkgs.requireFile {
              name = "Win11_25H2_English_x64_v2.iso";
              hash = "sha256-...";
              message = "nix-store --add-fixed sha256 Win11_25H2_English_x64_v2.iso";
            };
          };
        })
      ];
    };
  };
}
```

**What happens on the first switch:** with `vm.windowsIso` set, the VM installs itself,
headless, from a generated answer-file disc:
1. It wipes the VM's own disk.
2. It installs Windows 11 Pro with Microsoft's generic key (unactivated).
3. It creates an auto-logon local account, `frc`/`frc` by default.
4. On first logon, it installs **Phoenix Tuner X** (winget) and the season's **NI Game
   Tools** from the attached ISO, adds firewall rules for the DS, and powers off.

`systemctl status frc-windows-reprovision` shows progress. Afterwards, `frc-windows`
starts the VM and opens its screen. `frc-windows --reinstall` redoes the install from
scratch.

**Later switches:** changing anything that affects what's installed (the provisioning
options, the Windows ISO or the Game Tools ISO) reinstalls the VM the same way. RAM, CPU
and network changes just apply at the next start.

**One Driver Station at a time:** while the VM runs, it holds the DS ports on the host.

**Controllers:** hand them to the VM through the viewer's USB redirection menu, or list
them in `frc-ni.vm.usbPassthrough`.

### Options (`frc-ni.*`)

| Option | Default | |
| --- | --- | --- |
| `enable` | `false` | Everything below |
| `year` | latest | Season (`versions/<year>.json`) |
| `flasher.enable` | `true` | `frc-flash-roborio2` |
| `robotNetwork.{openFirewall,mdns,usbTether}` | `true` | Host-side DS ports, mDNS, roboRIO USB link |
| `vm.enable` | `true` | The `frc-windows` VM |
| `vm.windowsIso` | `null` | Your Windows ISO; turns on the unattended install |
| `vm.autoInstall.{username,password,phoenixTunerX,extraWingetPackages,…}` | | What gets installed |
| `vm.{memoryMiB,vcpus,diskSize}` | 6144 / 4 / 80G | |
| `vm.driverStationForwarding` | `true` | passt with UDP 1150/1160 + TCP 1750 forwarded (off: libvirt NAT) |
| `vm.robotInterface` | `null` | macvtap straight onto a robot NIC instead |
| `vm.usbPassthrough` | `[ ]` | USB devices (vendor/product) given to the VM |

`/etc/frc-ni/fingerprint` lists the store paths of the slow-to-build parts plus this
repo's source path. Tools like a rebuild wrapper can compare it to tell whether the FRC
tools are up to date, or rebuild exactly the installed version.

### roboRIO 2 SD card

```sh
sudo frc-flash-roborio2 /dev/sdX
```

## Adding a season

```sh
nix run .#frc-ni-update -- 2027 2027 27.0.0   # SEASON ISO_YEAR VERSION
```

This prefetches the ISO and finds the FRC Utilities package and the roboRIO 2 image's
cabinet key, then writes `versions/<season>.json`.

## Developing

`tools/fake-robot.py` answers DS control packets like a robot does, so the DS can be
tested without hardware. Set the DS team number to the host running it.

To try local changes in a system that uses this flake without pushing, override the
input: `nixos-rebuild … --override-input frc-ni-nix path:/path/to/FRC-NI-Nix`.

## History

The first version ran the NI Driver Station under Wine. It installed NI's MSIs into a Nix-built Wine
prefix, with .NET 4.0→4.8 in Windows 7 mode, and it worked against a real robot. The VM
replaced it because it also runs Phoenix Tuner X (CTRE's Android build is ARM64-only,
and the Windows build is a Store app Wine can't run), and it's competition-faithful.
That code is in commit `a760d75`.

## License

The Nix code is MIT. Everything fetched from NI is unfree and is downloaded from NI on
each machine, never redistributed.
