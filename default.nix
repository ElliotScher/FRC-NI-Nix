{
  pkgs ? import <nixpkgs> { config.allowUnfree = true; },
}:
let
  inherit (pkgs) lib callPackage;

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
    Everything FRC-NI-Nix builds from one season's NI FRC Game Tools ISO.

    `year` is the season (e.g. 2026). All year-specific data lives in
    `versions/<year>.json`; `frc-ni-update` generates it.
  */
  mkSeason =
    { year }:
    let
      v = versions.${toString year} or (throw "frc-ni: no versions/${toString year}.json");
      iso = callPackage ./pkgs/ni-iso { versionData = v; };
      feed = callPackage ./pkgs/ni-feed { inherit iso; };
      roborio2Image = callPackage ./pkgs/roborio2-sd-image {
        inherit feed;
        versionData = v;
      };
    in
    lib.recurseIntoAttrs {
      inherit iso feed roborio2Image;
      versionData = v;
      flashRoborio2 = callPackage ./pkgs/roborio2-sd-image/flasher.nix { inherit roborio2Image; };
    };

  perYear = lib.listToAttrs (
    map (
      y:
      lib.nameValuePair "y${toString y}" (mkSeason {
        year = y;
      })
    ) years
  );
in
perYear
// {
  inherit mkSeason years latestYear;
  latest = perYear."y${toString latestYear}";
  frc-ni-update = callPackage ./pkgs/frc-ni-update { };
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
