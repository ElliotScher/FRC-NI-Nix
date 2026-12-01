{
  description = "NI FRC Game Tools (Driver Station, roboRIO Imaging Tool, LabVIEW Dashboard) on NixOS via Wine, with a Windows VM fallback";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;

      # LabVIEW-based NI tools are x86-only.
      system = "x86_64-linux";

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfreePredicate =
            pkg: lib.hasPrefix "ni-frc" (lib.getName pkg) || (pkg.meta.frcNi or false);
        };

      pkgs = pkgsFor system;

      frcNi = import ./default.nix { inherit pkgs; };
    in
    {
      lib = {
        inherit (frcNi) mkGameTools years latestYear;
      };

      # nix build .#legacyPackages.x86_64-linux.y2026.driverStation
      legacyPackages.${system} = frcNi;

      packages.${system} = {
        inherit (frcNi) nipkg-tools frc-ni-update;
        default = frcNi.latest.driverStation;
        frc-driver-station = frcNi.latest.driverStation;
        frc-roborio-imaging-tool = frcNi.latest.imagingTool;
        frc-roborio2-sd-image = frcNi.latest.roborio2Image;
        frc-flash-roborio2 = frcNi.latest.flashRoborio2;
      };

      overlays.default = final: prev: {
        frc-ni = import ./default.nix { pkgs = final; };
      };

      nixosModules = {
        default = self.nixosModules.frc-ni;
        # Use this flake's pinned, tested build rather than rebuilding against the
        # importing system's nixpkgs (a different Wine is a different, untested prefix).
        frc-ni =
          { lib, ... }:
          {
            imports = [ ./modules/ni-tools.nix ];
            programs.frc-ni.packageSet = lib.mkDefault frcNi;
          };
        frc-windows-vm =
          { lib, ... }:
          {
            imports = [ ./modules/windows-vm.nix ];
            virtualisation.frc-windows-vm.packageSet = lib.mkDefault frcNi;
          };
      };

      checks.${system} = {
        nipkg-tools = frcNi.nipkg-tools;
        module = import ./tests/module.nix {
          inherit pkgs;
          modules = [
            self.nixosModules.frc-ni
            self.nixosModules.frc-windows-vm
          ];
        };
      };

      formatter.${system} = pkgs.nixfmt-tree;
    };
}
