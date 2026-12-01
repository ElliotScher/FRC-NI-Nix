{
  pkgs ? import <nixpkgs> { config.allowUnfree = true; },
}:
let
  inherit (pkgs) lib callPackage;

  nipkg-tools = callPackage ./pkgs/nipkg-tools/package.nix { };

  versionFiles = lib.filterAttrs (n: t: t == "regular" && lib.hasSuffix ".json" n) (
    builtins.readDir ./versions
  );

  versions = lib.mapAttrs' (
    file: _:
    let
      v = lib.importJSON (./versions + "/${file}");
    in
    lib.nameValuePair (toString v.year) v
  ) versionFiles;

  years = lib.sort lib.lessThan (map lib.toInt (lib.attrNames versions));
  latestYear = lib.last years;

  /**
    Build every NI tool for one FRC season.

    `year` is the season (e.g. 2026). All year-specific data lives in
    `versions/<year>.json`; see docs/adding-a-year.md.
  */
  mkGameTools =
    {
      year,
      # override bits of the version data, e.g. { wine = "wineWowPackages.staging"; }
      overrides ? { },
    }:
    let
      v = (versions.${toString year} or (throw "frc-ni: no versions/${toString year}.json")) // overrides;
      wine = lib.attrByPath (lib.splitString "." (
        v.wine or "wineWow64Packages.stable"
      )) (throw "frc-ni: unknown wine ${v.wine}") pkgs;

      iso = callPackage ./pkgs/ni-iso { versionData = v; };
      feed = callPackage ./pkgs/ni-feed { inherit iso; };
      prefix = callPackage ./pkgs/wine-prefix {
        inherit feed wine nipkg-tools;
        versionData = v;
      };
      mkNiApp = callPackage ./pkgs/frc-ni-app {
        inherit wine prefix;
        versionData = v;
      };
      roborio2Image = callPackage ./pkgs/roborio2-sd-image {
        inherit feed;
        versionData = v;
      };
    in
    lib.recurseIntoAttrs (
      {
        inherit
          iso
          feed
          prefix
          roborio2Image
          wine
          ;
        versionData = v;
        flashRoborio2 = callPackage ./pkgs/roborio2-sd-image/flasher.nix { inherit roborio2Image; };
        # A shell with WINEPREFIX set up, for poking at the install by hand.
        shell = mkNiApp {
          pname = "frc-ni-wine";
          exe = null;
          humanName = "FRC ${toString year} Wine shell";
        };
      }
      // lib.mapAttrs (
        tool: app:
        mkNiApp {
          pname = app.pname;
          humanName = app.name;
          exe = app.exe;
          icon = app.icon or null;
        }
      ) v.apps
    );

  perYear = lib.listToAttrs (
    map (
      y:
      lib.nameValuePair "y${toString y}" (mkGameTools {
        year = y;
      })
    ) years
  );
in
perYear
// {
  inherit
    nipkg-tools
    mkGameTools
    years
    latestYear
    ;
  latest = perYear."y${toString latestYear}";
  frc-ni-update = callPackage ./pkgs/frc-ni-update { inherit nipkg-tools; };
  # Function: options -> provisioning ISO for an unattended Windows VM install.
  mkWindowsProvision = import ./pkgs/windows-provision {
    inherit (pkgs)
      lib
      runCommand
      writeText
      xorriso
      libxml2
      ;
  };
}
