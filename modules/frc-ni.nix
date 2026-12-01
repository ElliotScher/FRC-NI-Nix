{
  config,
  lib,
  pkgs,
  ...
}:
let
  top = config.frc-ni;
  cfg = top.vm;

  frcNi = top.packageSet;

  # How the VM reaches the robot (see the driverStationForwarding option).
  network =
    if cfg.robotInterface != null then
      "direct"
    else if cfg.driverStationForwarding then
      "passt"
    else
      "nat";

  # What the VM's installed state depends on (not RAM/CPUs/network, which just
  # apply at the next start). When this changes, the VM is reinstalled.
  installFingerprint = builtins.hashString "sha256" (
    lib.concatStringsSep "\n" (lib.mapAttrsToList (n: v: "${n} ${v}") cfg.media)
  );
  marker = "${cfg.diskImage}.provisioned";
  autoInstall = cfg.autoInstall.enable && windowsIso != null;

  # Inbound ports the official DS listens on: robot status (UDP 1150) and FMS
  # (UDP 1160, TCP 1750). Everything else the DS/Tuner X does is outbound.
  dsPorts = {
    udp = [
      1150
      1160
    ];
    tcp = [ 1750 ];
  };
  gameToolsIso = if cfg.attachGameTools then frcNi."y${toString top.year}".iso else null;
  windowsIso = if cfg.windowsIso == null then null else toString cfg.windowsIso;

  provisionIso = frcNi.mkWindowsProvision {
    inherit (cfg.autoInstall)
      computerName
      username
      password
      timeZone
      ;
    wingetPackages =
      lib.optional cfg.autoInstall.phoenixTunerX {
        id = "9NVV4PWDW27Z";
        source = "msstore";
      }
      ++ cfg.autoInstall.extraWingetPackages;
    installGameTools = gameToolsIso != null;
  };

  cdrom = dev: path: bootOrder: ''
    <disk type="file" device="cdrom">
      <driver name="qemu" type="raw"/>
      <source file="${path}"/>
      <target dev="${dev}" bus="sata"/>
      <readonly/>
      ${lib.optionalString (bootOrder != null) "<boot order='${toString bootOrder}'/>"}
    </disk>
  '';

  usbHostdev = d: ''
    <hostdev mode="subsystem" type="usb" managed="yes">
      <source startupPolicy="optional">
        <vendor id="0x${d.vendor}"/>
        <product id="0x${d.product}"/>
      </source>
    </hostdev>
  '';

  domainXml = pkgs.writeText "${cfg.name}.xml" ''
    <domain type="kvm">
      <name>${cfg.name}</name>
      <memory unit="MiB">${toString cfg.memoryMiB}</memory>
      <vcpu>${toString cfg.vcpus}</vcpu>
      <os firmware="efi">
        <type arch="x86_64" machine="q35">hvm</type>
        <firmware>
          <feature enabled="no" name="secure-boot"/>
        </firmware>
      </os>
      <features>
        <acpi/><apic/>
        <hyperv mode="custom">
          <relaxed state="on"/><vapic state="on"/><spinlocks state="on" retries="8191"/>
        </hyperv>
      </features>
      <cpu mode="host-passthrough"/>
      <clock offset="localtime">
        <timer name="hypervclock" present="yes"/>
      </clock>
      <devices>
        <disk type="file" device="disk">
          <driver name="qemu" type="qcow2" discard="unmap"/>
          <source file="${cfg.diskImage}"/>
          <target dev="sda" bus="sata"/>
          <boot order='1'/>
        </disk>
        ${lib.optionalString (windowsIso != null) (cdrom "sdb" windowsIso 2)}
        ${lib.optionalString (gameToolsIso != null) (cdrom "sdc" gameToolsIso null)}
        ${lib.optionalString (cfg.virtioWinIso != null) (cdrom "sdd" cfg.virtioWinIso null)}
        ${lib.optionalString cfg.autoInstall.enable (cdrom "sde" provisionIso null)}
        ${
          if network == "direct" then
            ''
              <interface type="direct">
                <mac address="${cfg.macAddress}"/>
                <source dev="${cfg.robotInterface}" mode="bridge"/>
                <model type="e1000e"/>
              </interface>
            ''
          else if network == "passt" then
            ''
              <interface type="user">
                <mac address="${cfg.macAddress}"/>
                <backend type="passt"/>
                <model type="e1000e"/>
                <portForward proto="udp">
                  ${lib.concatMapStrings (p: "<range start='${toString p}'/>") dsPorts.udp}
                </portForward>
                <portForward proto="tcp">
                  ${lib.concatMapStrings (p: "<range start='${toString p}'/>") dsPorts.tcp}
                </portForward>
              </interface>
            ''
          else
            ''
              <interface type="network">
                <mac address="${cfg.macAddress}"/>
                <source network="default"/>
                <model type="e1000e"/>
              </interface>
            ''
        }
        <input type="tablet" bus="usb"/>
        <graphics type="spice" autoport="yes"><listen type="none"/></graphics>
        <video><model type="qxl"/></video>
        <channel type="spicevmc"><target type="virtio" name="com.redhat.spice.0"/></channel>
        <controller type="usb" model="qemu-xhci" ports="15"/>
        ${lib.concatStrings (
          lib.genList (_: ''<redirdev bus="usb" type="spicevmc"/>'') cfg.usbRedirChannels
        )}
        ${lib.concatMapStrings usbHostdev cfg.usbPassthrough}
        <tpm model="tpm-crb"><backend type="emulator" version="2.0"/></tpm>
      </devices>
    </domain>
  '';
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
  net = top.robotNetwork;

  season =
    frcNi."y${toString top.year}"
      or (throw "frc-ni.year: no ${toString top.year} in packageSet (have ${toString frcNi.years})");
in
{
  options.frc-ni = {
    enable = lib.mkEnableOption ''
      the FRC robot tools: the self-installing "frc-windows" VM (official NI Driver
      Station, Phoenix Tuner X), the roboRIO 2 SD card flasher, and the host-side
      robot networking (DS ports, mDNS, roboRIO USB link)
    '';

    packageSet = lib.mkOption {
      type = lib.types.attrs;
      default = import ../default.nix { inherit pkgs; };
      defaultText = lib.literalExpression "FRC-NI-Nix's package set built from your pkgs";
      description = ''
        FRC-NI-Nix package set. The flake's `nixosModules.default` sets this to the
        flake's own pinned build, which is the tested one.
      '';
    };

    source = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      internal = true;
      description = ''
        The FRC-NI-Nix source this module came from (set by the flake). Recorded in
        /etc/frc-ni/fingerprint so tooling can rebuild exactly this version.
      '';
    };

    year = lib.mkOption {
      type = lib.types.int;
      default = top.packageSet.latestYear;
      defaultText = lib.literalExpression "packageSet.latestYear";
      example = 2026;
      description = "FRC season whose NI Game Tools (and roboRIO 2 image) to use.";
    };

    flasher.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install `frc-flash-roborio2`, which writes the season's roboRIO 2 SD image to a card.";
    };

    robotNetwork = {
      openFirewall = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Open the Driver Station's inbound ports on the host: UDP 1150 (robot status),
          UDP 1160 and TCP 1750 (FMS). The VM's DS forwarding receives them here.
        '';
      };
      mdns = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable Avahi + nss-mdns so roborio-TEAM-frc.local resolves on the host.";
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

    packages = lib.mkOption {
      type = lib.types.attrsOf lib.types.package;
      readOnly = true;
      default = lib.optionalAttrs (top.flasher.enable && season.flashRoborio2 != null) {
        flashRoborio2 = season.flashRoborio2;
      };
      defaultText = lib.literalExpression "the enabled tool packages";
      description = "Installed tool packages, by name (read-only; part of the fingerprint).";
    };

    vm = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          The "frc-windows" libvirt VM running the official NI Driver Station and
          Phoenix Tuner X (on by default with `frc-ni.enable`).
        '';
      };

      attachGameTools = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Attach the season's NI Game Tools ISO and install it during provisioning.";
      };

      name = lib.mkOption {
        type = lib.types.str;
        default = "frc-windows";
      };

      users = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Users to add to the libvirtd group.";
      };

      diskImage = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/libvirt/images/frc-windows.qcow2";
        description = "qcow2 disk; created on first boot if missing.";
      };

      diskSize = lib.mkOption {
        type = lib.types.str;
        default = "80G";
      };

      windowsIso = lib.mkOption {
        type = lib.types.nullOr (lib.types.either lib.types.package lib.types.str);
        default = null;
        example = lib.literalExpression ''
          pkgs.requireFile {
            name = "Win11_25H2_English_x64_v2.iso";
            hash = "sha256-...";
            message = "nix-store --add-fixed sha256 Win11_25H2_English_x64_v2.iso";
          }
        '';
        description = ''
          Windows installer ISO you supply (Windows is not redistributable). A
          `requireFile` derivation keeps it pinned in the Nix store, which libvirt can
          always read; a plain path works too.
        '';
      };

      autoInstall = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = cfg.windowsIso != null;
          defaultText = lib.literalExpression "windowsIso != null";
          description = ''
            Attach a generated answer-file disc so Windows installs itself: it wipes the
            VM's own disk, installs Windows, creates an auto-logon local account, and on
            first logon installs Phoenix Tuner X (winget) and the NI Game Tools (from the
            attached Game Tools ISO), then powers off. `rebuild`-style tooling waits for that.
          '';
        };
        computerName = lib.mkOption {
          type = lib.types.str;
          default = "FRC-DS";
        };
        username = lib.mkOption {
          type = lib.types.str;
          default = "frc";
        };
        password = lib.mkOption {
          type = lib.types.str;
          default = "frc";
          description = "Local account password. Stored in the Nix store; only used inside the VM.";
        };
        timeZone = lib.mkOption {
          type = lib.types.str;
          default = "Eastern Standard Time";
          description = "Windows time zone name (`tzutil /l`).";
        };
        phoenixTunerX = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Install CTRE Phoenix Tuner X from the Microsoft Store via winget.";
        };
        extraWingetPackages = lib.mkOption {
          type = lib.types.listOf (lib.types.attrsOf lib.types.str);
          default = [ ];
          example = [
            {
              id = "REVRobotics.REVHardwareClient";
              source = "winget";
            }
          ];
          description = "More winget packages to install at first logon (`id`, `source`).";
        };
      };

      virtioWinIso = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = lib.literalExpression ''"''${pkgs.virtio-win.src}"'';
        description = "Optional virtio-win driver/guest-tools ISO to attach.";
      };

      memoryMiB = lib.mkOption {
        type = lib.types.ints.positive;
        default = 6144;
      };

      vcpus = lib.mkOption {
        type = lib.types.ints.positive;
        default = 4;
      };

      driverStationForwarding = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Network the VM through passt (user-mode networking) instead of libvirt's NAT,
          forwarding the official Driver Station's inbound ports from the host into the
          VM: UDP 1150 (robot status) plus UDP 1160 / TCP 1750 (FMS). The robot sends
          status to the address it saw the DS packets come from, which is the host;
          without this forwarding (plain NAT) the DS in the VM never hears back, though
          Phoenix Tuner X still works. While the VM runs, nothing else on the host can
          use those ports (one Driver Station at a time).
        '';
      };

      macAddress = lib.mkOption {
        type = lib.types.str;
        default = "52:54:00:f1:c0:01";
        description = "Fixed MAC for the VM's NIC, so Windows keeps seeing the same adapter.";
      };

      robotInterface = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "enp3s0";
        description = ''
          Host NIC that faces the robot (Ethernet to the radio / roboRIO). Overrides
          driverStationForwarding: the VM gets a macvtap on this NIC and sits on the robot
          subnet directly (Windows then needs an address there, e.g. static 10.TE.AM.6).
          The host and guest can't talk to each other over that NIC, and the VM won't
          start while the NIC is missing (USB adapters).
        '';
      };

      usbPassthrough = lib.mkOption {
        type = lib.types.listOf (
          lib.types.submodule {
            options = {
              vendor = lib.mkOption {
                type = lib.types.str;
                description = "USB vendor ID, hex without 0x (e.g. 3923 for NI).";
              };
              product = lib.mkOption {
                type = lib.types.str;
                description = "USB product ID, hex without 0x (see lsusb).";
              };
            };
          }
        );
        default = [ ];
        example = [
          {
            vendor = "3923";
            product = "xxxx";
          }
        ];
        description = ''
          USB devices handed to the VM automatically when present (roboRIO, CANivore, a
          specific joystick). Look IDs up with `lsusb`. For ad-hoc devices use SPICE USB
          redirection in virt-manager / remote-viewer instead.
        '';
      };

      usbRedirChannels = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 4;
        description = "Number of SPICE USB redirection slots.";
      };

      media = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        readOnly = true;
        default = lib.filterAttrs (_: v: v != null) {
          windows = windowsIso;
          gameTools = if gameToolsIso == null then null else toString gameToolsIso;
          provision = if cfg.autoInstall.enable then toString provisionIso else null;
        };
        defaultText = lib.literalExpression "store paths of the attached discs";
        description = "Store paths of the discs attached to the VM, by name (read-only).";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf top.enable {
      environment.systemPackages = lib.attrValues top.packages;

      # What tooling (e.g. NixHub's rebuild hook) compares to tell whether the FRC
      # tools are up to date: the store paths of the slow-to-build/download parts.
      # `source` is the FRC-NI-Nix source they came from, so this exact version
      # can be rebuilt (and it stays alive as part of the system).
      environment.etc."frc-ni/fingerprint".text =
        lib.concatStringsSep "\n" (
          lib.optional (top.source != null) "source ${top.source}"
          ++ lib.mapAttrsToList (n: p: "pkg-${n} ${p}") top.packages
          ++ lib.optionals cfg.enable (lib.mapAttrsToList (n: p: "vm-${n} ${p}") cfg.media)
        )
        + "\n";

      networking.firewall = lib.mkIf net.openFirewall {
        allowedUDPPorts = [
          1150
          1160
        ];
        allowedTCPPorts = [ 1750 ];
      };

      services.avahi = lib.mkIf net.mdns {
        enable = true;
        nssmdns4 = true;
      };

      boot.kernelModules = lib.mkIf net.usbTether usbNetDrivers;

      networking.networkmanager.ensureProfiles.profiles =
        lib.mkIf (net.usbTether && config.networking.networkmanager.enable)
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
        lib.mkIf (net.usbTether && config.networking.useNetworkd)
          {
            matchConfig.Driver = lib.concatStringsSep " " usbNetDrivers;
            networkConfig.DHCP = "ipv4";
            address = [ usbStaticAddress ];
            dhcpV4Config.UseRoutes = false;
            linkConfig.RequiredForOnline = "no";
          };
    })

    (lib.mkIf (top.enable && cfg.enable) {
      environment.systemPackages = [
        (pkgs.writeShellApplication {
          name = cfg.name;
          runtimeInputs = [
            config.virtualisation.libvirtd.package
            pkgs.virt-viewer
            pkgs.gawk
            pkgs.coreutils
            pkgs.iproute2
            pkgs.gnugrep
          ];
          text = ''
            # virsh output is parsed below; keep it untranslated
            export LC_ALL=C
            c=qemu:///system
            dom=${cfg.name}
            disk=${lib.escapeShellArg cfg.diskImage}

            reinstall=0
            yes=0
            for arg in "$@"; do
              case $arg in
                --reinstall) reinstall=1 ;;
                -y|--yes) yes=1 ;;
                -h|--help)
                  echo "usage: $dom [--reinstall [--yes]]"
                  echo "  Start the $dom VM (installing Windows on first run) and open its screen."
                  echo "  --reinstall  erase the VM's disk and redo the unattended install and"
                  echo "               provisioning from scratch, exactly like a first run"
                  exit 0 ;;
                *) echo "$dom: unknown argument: $arg (see --help)" >&2; exit 2 ;;
              esac
            done

            start_args=()
            if [ $reinstall = 1 ]; then
              if [ $yes = 0 ]; then
                echo "This ERASES the $dom VM's disk (Windows and everything in it) and"
                echo "reinstalls it from scratch (30-60 min)."
                read -r -p "Type $dom to continue: " confirm
                [ "$confirm" = "$dom" ] || { echo "aborted" >&2; exit 1; }
              fi
              if [ "$(virsh -c "$c" domstate "$dom")" != "shut off" ]; then
                virsh -c "$c" destroy "$dom" >/dev/null
              fi
              # The disk is root's; libvirt (which you can use as a libvirtd member)
              # recreates it through whichever storage pool covers its directory.
              for pool in $(virsh -c "$c" pool-list --name); do
                virsh -c "$c" pool-refresh "$pool" >/dev/null 2>&1 || true
              done
              pool=$(virsh -c "$c" vol-pool "$disk" 2>/dev/null | head -n1 || true)
              if [ -z "$pool" ]; then
                echo "$dom: no libvirt storage pool covers $disk; recreate it by hand:" >&2
                echo "  sudo rm $disk && sudo systemctl restart $dom-define" >&2
                exit 1
              fi
              virsh -c "$c" vol-delete "$disk" >/dev/null
              virsh -c "$c" vol-create-as "$pool" "$(basename "$disk")" ${cfg.diskSize} --format qcow2 >/dev/null
              # UEFI boot entries still point at the old install
              start_args+=(--reset-nvram)
              echo "$dom: disk erased" >&2
            fi
            ${lib.optionalString (network == "nat") ''
              # libvirt's NAT network must be up for the VM's NIC. Ask for the active
              # network names (no output parsing), and tolerate "already active".
              active_nets=" $(virsh -c "$c" net-list --name | tr '\n' ' ') "
              if [[ "$active_nets" != *" default "* ]]; then
                virsh -c "$c" net-start default 2>/dev/null \
                  || virsh -c "$c" net-list --name | grep -qx default
              fi
            ''}
            if [ "$(virsh -c "$c" domstate "$dom")" != running ]; then
              ${lib.optionalString (network == "passt") ''
                # passt listens on the DS ports on the host; something else holding
                # one (usually the Wine Driver Station) makes the VM fail to start.
                busy=$(ss -Hlun '( ${
                  lib.concatMapStringsSep " or " (p: "sport = :${toString p}") dsPorts.udp
                } )'; ss -Hltn '( ${lib.concatMapStringsSep " or " (p: "sport = :${toString p}") dsPorts.tcp} )')
                if [ -n "$busy" ]; then
                  echo "$dom: the Driver Station ports (UDP ${
                    lib.concatMapStringsSep "/" toString dsPorts.udp
                  }, TCP ${lib.concatMapStringsSep "/" toString dsPorts.tcp}) are in use on this machine:" >&2
                  printf '%s\n' "$busy" >&2
                  echo "  Close the other Driver Station and run $dom again." >&2
                  exit 1
                fi
              ''}
              alloc=$(virsh -c "$c" domblkinfo "$dom" sda | awk '/^Allocation:/ {print $2}')
              virsh -c "$c" start "''${start_args[@]}" "$dom"
              if [ "''${alloc:-0}" -lt 1073741824 ]; then
                echo "$dom: empty disk, starting the unattended Windows install." >&2
                echo "  It takes 30-60 min and reboots several times; leave it alone until" >&2
                printf '%s\n' '  it reboots to the desktop after provisioning (log: C:\frc-provision.log).' >&2
                # get past the installer's "Press any key to boot from CD" prompt
                ( for _ in $(seq 20); do sleep 1; virsh -c "$c" send-key "$dom" KEY_ENTER >/dev/null 2>&1 || true; done ) &
              fi
            fi
            # spice-gtk logs a harmless assertion ("auto_usbredir_reqs > 0") whenever
            # the window gains/loses focus; keep it out of the terminal.
            exec virt-viewer --connect "$c" --attach "$dom" \
              2> >(grep --line-buffered -v -e 'auto_usbredir_reqs' -e '^$' >&2)
          '';
        })
      ];

      virtualisation.libvirtd = {
        enable = true;
        qemu.swtpm.enable = true;
      };
      virtualisation.spiceUSBRedirection.enable = true;
      programs.virt-manager.enable = true;

      users.groups.libvirtd.members = cfg.users;

      # libvirt runs passt from its own PATH (network == "passt").
      systemd.services.libvirtd.path = lib.mkIf (network == "passt") [ pkgs.passt ];

      systemd.services."${cfg.name}-define" = {
        description = "Define the ${cfg.name} libvirt domain";
        after = [ "libvirtd.service" ];
        requires = [ "libvirtd.service" ];
        wantedBy = [ "multi-user.target" ];
        path = [
          config.virtualisation.libvirtd.package
          pkgs.qemu_kvm
          pkgs.coreutils
          pkgs.systemd
          pkgs.gnugrep
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          ${lib.optionalString (!autoInstall) ''
            if [ ! -e ${lib.escapeShellArg cfg.diskImage} ]; then
              mkdir -p "$(dirname ${lib.escapeShellArg cfg.diskImage})"
              qemu-img create -f qcow2 ${lib.escapeShellArg cfg.diskImage} ${cfg.diskSize}
            fi
          ''}
          ${lib.optionalString (network == "nat") ''
            virsh net-info default >/dev/null 2>&1 && virsh net-start default 2>/dev/null || true
          ''}
          ${lib.optionalString (network == "passt") ''
            # NixOS never restarts libvirtd on a switch (running VMs survive a
            # restart anyway), so a daemon started before passt was added to its
            # PATH can't start this VM. Restart it once in that case.
            pid=$(systemctl show -p MainPID --value libvirtd.service)
            if [ "$pid" -gt 0 ] && ! tr '\0' '\n' < "/proc/$pid/environ" | grep -q '^PATH=.*${pkgs.passt}'; then
              echo "restarting libvirtd so it can find passt"
              systemctl restart libvirtd.service
              for _ in $(seq 30); do virsh version >/dev/null 2>&1 && break; sleep 1; done
            fi
          ''}
          # Redefine in place: keep the existing domain's UUID (libvirt refuses a
          # same-named definition without it, and the TPM state is keyed on it).
          xml=${domainXml}
          if uuid=$(virsh domuuid ${cfg.name} 2>/dev/null) && [ -n "$uuid" ]; then
            tmp=$(mktemp)
            sed "s|<name>${cfg.name}</name>|<name>${cfg.name}</name><uuid>$uuid</uuid>|" "$xml" > "$tmp"
            xml=$tmp
          fi
          virsh define "$xml"
          [ "$xml" = ${domainXml} ] || rm -f "$xml"
          ${lib.optionalString autoInstall ''
            # Reinstall when there's no disk yet or the install settings changed
            # (in the background, so the switch doesn't wait on it).
            if [ ! -e ${lib.escapeShellArg cfg.diskImage} ] \
              || [ "$(cat ${lib.escapeShellArg marker} 2>/dev/null)" != ${installFingerprint} ]; then
              echo "${cfg.name}: install settings changed (or no disk yet); reinstalling in the background"
              echo "  (follow it with: journalctl -fu ${cfg.name}-reprovision)"
              systemctl start --no-block ${cfg.name}-reprovision.service
            fi
          ''}
        '';
      };

      # Erase the VM's disk and redo the unattended install + provisioning, exactly
      # like a first install. Started by the define service when needed.
      systemd.services."${cfg.name}-reprovision" = lib.mkIf autoInstall {
        description = "Reinstall the ${cfg.name} VM from scratch";
        after = [
          "libvirtd.service"
          "${cfg.name}-define.service"
        ];
        requires = [ "libvirtd.service" ];
        path = [
          config.virtualisation.libvirtd.package
          pkgs.qemu_kvm
          pkgs.coreutils
          pkgs.iproute2
        ];
        serviceConfig = {
          Type = "oneshot";
          # Windows install + provisioning (winget, NI Game Tools) runs here.
          TimeoutStartSec = "4h";
        };
        script = ''
          export LC_ALL=C
          dom=${cfg.name}
          disk=${lib.escapeShellArg cfg.diskImage}

          if [ "$(virsh domstate "$dom")" != "shut off" ]; then
            echo "shutting down $dom (Windows gets up to 5 minutes)"
            virsh shutdown "$dom" || true
            for _ in $(seq 300); do
              [ "$(virsh domstate "$dom")" = "shut off" ] && break
              sleep 1
            done
            [ "$(virsh domstate "$dom")" = "shut off" ] || virsh destroy "$dom"
          fi

          rm -f "$disk"
          mkdir -p "$(dirname "$disk")"
          qemu-img create -f qcow2 "$disk" ${cfg.diskSize}
          echo ${installFingerprint} > ${lib.escapeShellArg marker}
          echo "disk erased; starting the unattended install"

          ${lib.optionalString (network == "passt") ''
            if [ -n "$(ss -Hlun '( ${
              lib.concatMapStringsSep " or " (p: "sport = :${toString p}") dsPorts.udp
            } )')$(ss -Hltn '( ${
              lib.concatMapStringsSep " or " (p: "sport = :${toString p}") dsPorts.tcp
            } )')" ]; then
              echo "the Driver Station ports are in use (another DS running?); not starting $dom."
              echo "Run ${cfg.name} to start the install."
              exit 0
            fi
          ''}
          if ! virsh start --reset-nvram "$dom"; then
            echo "couldn't start $dom; run ${cfg.name} to start the install."
            exit 0
          fi
          # get past the installer's "Press any key to boot from CD" prompt
          for _ in $(seq 20); do
            sleep 1
            virsh send-key "$dom" KEY_ENTER >/dev/null 2>&1 || true
          done
          echo "installing Windows, then Phoenix Tuner X and the NI Game Tools (30-60 min, headless;"
          echo "  watch it with ${cfg.name}). The VM powers off when it's done."

          # The provisioning script powers the VM off as its last step.
          start=$(date +%s)
          while [ "$(virsh domstate "$dom")" != "shut off" ]; do
            sleep 15
            elapsed=$(( ($(date +%s) - start) / 60 ))
            if [ $elapsed -gt 0 ] && [ $(( elapsed % 5 )) -eq 0 ] && [ "''${last:-}" != $elapsed ]; then
              echo "  still installing ($elapsed min)"
              last=$elapsed
            fi
            if [ $elapsed -ge 180 ]; then
              echo "gave up waiting after 3 hours; check C:\\frc-provision.log in the VM (${cfg.name})"
              exit 1
            fi
          done
          echo "install finished in $(( ($(date +%s) - start) / 60 )) min; start the VM with ${cfg.name}"
        '';
      };
    })
  ];
}
