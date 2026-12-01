{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.frc-ni;

  # The roboRIO's USB-B port shows up as a USB network device. Which class
  # driver binds depends on the roboRIO/image: cdc_eem has been seen on a
  # 2026-imaged roboRIO; RNDIS/ECM/NCM are covered too.
  usbNetDrivers = [
    "cdc_eem"
    "cdc_ether"
    "cdc_ncm"
    "rndis_host"
  ];
  # The roboRIO is 172.22.11.2 on that link and normally hands out 172.22.11.1
  # by DHCP. A static address on the same /24 means the DS still reaches it if
  # that DHCP server doesn't answer.
  usbStaticAddress = "172.22.11.5/24";
  frcNi = cfg.packageSet;
  tools =
    frcNi."y${toString cfg.year}"
      or (throw "programs.frc-ni.year: no ${toString cfg.year} in packageSet (have ${toString frcNi.years})");

  # Common FRC controller vendors; hidraw nodes need uaccess for Wine's winebus.
  defaultJoystickVendors = [
    "045e" # Microsoft (Xbox)
    "054c" # Sony
    "057e" # Nintendo
    "046d" # Logitech
    "044f" # Thrustmaster
    "06a3" # Saitek
    "0738" # Mad Catz
    "0f0d" # Hori
    "0079" # DragonRise (generic pads, many button boards)
    "2dc8" # 8BitDo
    "28de" # Valve
    "3537" # GameSir
    "1209" # pid.codes (custom button boards)
    "2341" # Arduino (custom button boards)
    "239a" # Adafruit (custom button boards)
  ];
in
{
  options.programs.frc-ni = {
    enable = lib.mkEnableOption "the NI FRC Game Tools (Driver Station etc.) under Wine";

    packageSet = lib.mkOption {
      type = lib.types.attrs;
      default = pkgs.frc-ni or (import ../default.nix { inherit pkgs; });
      defaultText = lib.literalExpression "pkgs.frc-ni, or the package set built from your pkgs";
      description = ''
        FRC-NI-Nix package set (per-year attribute sets). The flake's nixosModules
        set this to the flake's own pinned build, which is the tested one.
      '';
    };

    year = lib.mkOption {
      type = lib.types.int;
      default = cfg.packageSet.latestYear;
      defaultText = lib.literalExpression "packageSet.latestYear";
      example = 2026;
      description = "FRC season whose Game Tools to install.";
    };

    packages = lib.mkOption {
      type = lib.types.attrsOf lib.types.package;
      readOnly = true;
      default = lib.filterAttrs (_: p: p != null) (lib.genAttrs cfg.tools (t: tools.${t}));
      defaultText = lib.literalExpression "the selected `tools` for `year`";
      description = ''
        The selected tools' packages, by name (read-only). Their store paths change
        exactly when the slow-to-build parts change (Wine prefix, ISO), so they
        make a good "is this up to date?" fingerprint.
      '';
    };

    tools = lib.mkOption {
      type = lib.types.listOf (
        lib.types.enum [
          "driverStation"
          "logViewer"
          "dashboard"
          "imagingTool"
          "flashRoborio2"
        ]
      );
      default = [
        "driverStation"
        "logViewer"
        "dashboard"
        "flashRoborio2"
      ];
      description = "Which tools to put on PATH / in the app menu.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Open the inbound ports the Driver Station listens on: UDP 1150 (robot status),
        UDP 1160 and TCP 1750 (FMS).
      '';
    };

    mdns = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Avahi + nss-mdns so roborio-TEAM-frc.local resolves (Wine uses the host resolver).";
    };

    joystickAccess = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Give the logged-in user access to controller hidraw nodes, which Wine's winebus uses.";
    };

    joystickVendorIds = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = defaultJoystickVendors;
      description = "USB vendor IDs (lowercase hex) whose hidraw nodes get uaccess.";
    };

    usbTether = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Configure the roboRIO's USB network link (roboRIO at 172.22.11.2): DHCP plus a
        static 172.22.11.5/24 fallback, never the default route.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = lib.attrValues cfg.packages;

    networking.firewall = lib.mkIf cfg.openFirewall {
      allowedUDPPorts = [
        1150
        1160
      ];
      allowedTCPPorts = [ 1750 ];
    };

    services.avahi = lib.mkIf cfg.mdns {
      enable = true;
      nssmdns4 = true;
    };

    services.udev.extraRules = lib.mkIf cfg.joystickAccess (
      lib.concatMapStrings (vid: ''
        KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="${vid}", TAG+="uaccess"
      '') cfg.joystickVendorIds
    );

    boot.kernelModules = lib.mkIf cfg.usbTether usbNetDrivers;

    networking.networkmanager.ensureProfiles.profiles =
      lib.mkIf (cfg.usbTether && config.networking.networkmanager.enable)
        {
          roborio-usb = {
            connection = {
              id = "roboRIO USB";
              type = "ethernet";
              autoconnect-priority = "50";
            };
            match.driver = lib.concatStringsSep ";" usbNetDrivers;
            ipv4 = {
              method = "auto";
              address1 = usbStaticAddress;
              never-default = "true";
              # keep the link (and the static address) up when DHCP never answers
              may-fail = "true";
              dhcp-timeout = "2147483647";
            };
            ipv6.method = "disabled";
          };
        };

    systemd.network.networks."40-roborio-usb" =
      lib.mkIf (cfg.usbTether && config.networking.useNetworkd)
        {
          matchConfig.Driver = lib.concatStringsSep " " usbNetDrivers;
          networkConfig.DHCP = "ipv4";
          address = [ usbStaticAddress ];
          dhcpV4Config.UseRoutes = false;
          linkConfig.RequiredForOnline = "no";
        };
  };
}
