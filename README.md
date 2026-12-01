# FRC-NI-Nix

The NI FRC Game Tools (Driver Station, DS Log Viewer, LabVIEW Dashboard, roboRIO
Imaging Tool) on NixOS, for the 2026 roboRIO season.

- **Wine first.** NI's offline Game Tools ISO is fetched from NI's public server. Its NI
  Package Manager feed is read without NIPM, and every package's MSI is installed with
  Wine's `msiexec` in dependency order, following the package's own `instructions` file.
  The result is a read-only Wine prefix in the Nix store, and each launcher copies it into
  `~/.local/share/frc-ni/<year>/` on first run.
- **Native where possible.** The roboRIO 2.0 SD image comes straight out of the
  Utilities MSI's cabinet, and `frc-flash-roborio2` writes it to a card. No Wine is
  involved.
- **Windows VM fallback.** This is a declarative libvirt VM with the Game Tools ISO
  attached, USB passthrough, and a macvtap on the robot NIC. Use it for anything Wine
  can't run, and for competitions.
- **Phoenix Tuner X** runs in the Windows VM, installed automatically. CTRE's Android
  build is ARM64-only, so it can't run in Waydroid on an x86_64 laptop, and the Windows
  build is a Store app that Wine can't run.

> **Competition use:** only the official DS on real Windows is competition-safe. Use the
> VM module or a Windows laptop at events. The Wine path is for the shop.

See [docs/compat.md](docs/compat.md) for what has been verified, per tool and per year.

## Season

| Season | ISO | Driver Station package | roboRIO 2 SD image |
| --- | --- | --- | --- |
| 2026 | `ni-frc-2026-game-tools_26.0.0` | `ni-frc-driver-station` | v1.2 |

Only 2026 is shipped, but nothing in the Nix code is year-specific. Adding a season is a
new `versions/<season>.json` (see [Adding a season](#adding-a-season)). 2027 and later
(Systemcore) are out of scope. The new FIRST Driver Station is a different,
cross-platform app.

## Usage

### NixOS

```nix
{
  inputs.frc-ni.url = "github:<you>/FRC-NI-Nix";

  outputs = { nixpkgs, frc-ni, ... }: {
    nixosConfigurations.laptop = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        frc-ni.nixosModules.frc-ni
        {
          programs.frc-ni = {
            enable = true;
            year = 2026;
            # tools = [ "driverStation" "logViewer" "dashboard" "imagingTool" "flashRoborio2" ];
          };
        }
      ];
    };
  };
}
```

`programs.frc-ni` also:

- opens the DS's inbound ports (UDP 1150 and 1160, TCP 1750);
- enables Avahi + nss-mdns so `roborio-TEAM-frc.local` resolves;
- adds `uaccess` udev rules for controller hidraw nodes, which Wine's `winebus` reads;
- sets up the roboRIO's USB network link (roboRIO at `172.22.11.2`; `cdc_eem`,
  `cdc_ether`, `cdc_ncm` or `rndis_host`): DHCP plus a static `172.22.11.5/24`
  fallback, never the default route.

### Without the module

```sh
nix run github:<you>/FRC-NI-Nix#frc-driver-station                       # latest season
nix run github:<you>/FRC-NI-Nix#legacyPackages.x86_64-linux.y2026.dashboard
nix run github:<you>/FRC-NI-Nix#legacyPackages.x86_64-linux.y2026.shell -- winecfg   # runs frc-ni-wine
sudo nix run github:<you>/FRC-NI-Nix#frc-flash-roborio2 -- /dev/sdX
```

Each `yYYYY` attribute set has `driverStation`, `logViewer`, `dashboard`, `imagingTool`,
`roborio2Image`, `flashRoborio2`, `shell` (a shell with `WINEPREFIX` set), `prefix`,
`feed` and `iso`.

The first build downloads the ISO (1.2–1.9 GB) and installs about 45 MSIs into a prefix,
which takes a few minutes. The first launch copies the prefix (~2 GB) into
`~/.local/share/frc-ni/<year>/prefix`. DS settings and logs are kept in
`~/.local/share/frc-ni/<year>/userdata`, so they survive upgrades. Set `FRC_NI_HOME`
to move that directory.

### Windows VM

```nix
imports = [ frc-ni.nixosModules.frc-windows-vm ];
virtualisation.frc-windows-vm = {
  enable = true;
  users = [ "you" ];
  # You supply Windows (not redistributable); add it once with
  #   nix-store --add-fixed sha256 Win11_25H2_English_x64_v2.iso
  windowsIso = pkgs.requireFile {
    name = "Win11_25H2_English_x64_v2.iso";
    hash = "sha256-...";
    message = "nix-store --add-fixed sha256 Win11_25H2_English_x64_v2.iso";
  };
  # autoInstall.phoenixTunerX = true;   # default
  # robotInterface = "enp3s0";          # only needed for the official DS inside the VM
};
```

With `windowsIso` set, the VM installs itself. A generated answer-file disc wipes the
VM's own disk, installs Windows 11 Pro with Microsoft's generic key (unactivated), and
creates an auto-logon local account (`frc`/`frc` by default). On first logon it installs
**Phoenix Tuner X** with `winget` and the season's **NI Game Tools** from the attached
ISO, then reboots. Run `frc-windows` to start the VM and open its screen. The first run
does the whole install, which takes 30–60 minutes; the log is `C:\frc-provision.log`.

Phoenix Tuner X works over libvirt's default NAT network: it connects out to the
robot's Phoenix diagnostic server (`10.TE.AM.2` or your static roboRIO IP, port 1250).
The official DS inside the VM needs the robot to reach it, so for that set
`robotInterface` (a macvtap on the robot NIC) or forward the roboRIO's USB device with
`usbPassthrough`.

## How it works

```
NI ISO ──7z──▶ feed (feeds/ + pool/*.nipkg)
                 │  nipkg-tools: parse Packages index, resolve Depends closure,
                 │  topo-sort, read each package's `instructions`
                 ▼
   Windows 7 mode: Microsoft .NET 4.0 (gives mscoree.dll) → mscoree=native → NI's .NET 4.8
                 ▼
          wine msiexec /i <msi> /qn   (per package, dependency order, Windows 10 mode)
                 ▼
     read-only prefix in /nix/store ──cp on first run──▶ ~/.local/share/frc-ni/<year>/prefix
```

The DS needs the real .NET Framework: wine-mono crashes in NI's LabVIEW .NET interop.
[docs/compat.md](docs/compat.md) explains why the .NET steps are ordered this way.

`tools/fake-robot.py` answers DS control packets like a robot, so the DS can be tested
without hardware: set the team number to `127.0.0.1`.

`nipkg-tools` (`pkgs/nipkg-tools`) is a small stdlib-only Python tool. Its commands are
`feeds`, `list`, `closure`, `inspect`, `plan`, `install` and `unpack`.

## Adding a season

```sh
nix run .#frc-ni-update -- 2025 2025 25.0.1   # SEASON ISO_YEAR VERSION
```

This prefetches the ISO and finds the DS and Utilities packages, the LabVIEW year (for the
Imaging Tool path) and the roboRIO 2 image's cabinet key. It then writes
`versions/<season>.json`. Nothing in the Nix code is year-specific.

## License

The Nix code and `nipkg-tools` are MIT. Everything fetched from NI is unfree and is
never redistributed by this repo: each user's machine downloads it from NI.
