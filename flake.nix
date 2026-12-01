{
  description = "FRC robot tools on NixOS: a self-installing Windows VM with the official NI Driver Station and Phoenix Tuner X, plus a roboRIO 2 SD flasher";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;

      # The NI tools and the Windows VM are x86-only.
      system = "x86_64-linux";

      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfreePredicate =
          pkg: lib.hasPrefix "ni-frc" (lib.getName pkg) || (pkg.meta.frcNi or false);
      };

      frcNi = import ./default.nix { inherit pkgs; };
    in
    {
      lib = {
        inherit (frcNi) mkSeason years latestYear;
      };

      # nix build .#legacyPackages.x86_64-linux.y2026.roborio2Image
      legacyPackages.${system} = frcNi;

      packages.${system} = {
        inherit (frcNi) frc-ni-update;
        default = frcNi.latest.flashRoborio2;
        frc-flash-roborio2 = frcNi.latest.flashRoborio2;
        frc-roborio2-sd-image = frcNi.latest.roborio2Image;
      };

      # One module, one namespace: `frc-ni.*`. It uses this flake's pinned (tested)
      # package set rather than rebuilding against the importing system's nixpkgs.
      nixosModules.default =
        { lib, ... }:
        {
          imports = [ ./modules/frc-ni.nix ];
          frc-ni.packageSet = lib.mkDefault frcNi;
          frc-ni.source = lib.mkDefault self.outPath;
        };

      checks.${system} = {
        module = import ./tests/module.nix {
          inherit pkgs;
          module = self.nixosModules.default;
        };
      };

      formatter.${system} = pkgs.nixfmt-tree;
    };
}
