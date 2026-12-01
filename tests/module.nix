# NixOS VM test for the frc-ni module. The flasher and the Game Tools disc are off
# (they need the 1.5 GB NI ISO); a dummy "Windows ISO" drives the VM lifecycle.
{ pkgs, module }:
pkgs.testers.runNixOSTest {
  name = "frc-ni-modules";

  nodes.machine =
    { ... }:
    {
      imports = [ module ];
      virtualisation.memorySize = 3072;

      frc-ni = {
        enable = true;
        flasher.enable = false;
        vm = {
          attachGameTools = false;
          diskSize = "1G";
          memoryMiB = 512;
          vcpus = 1;
          # a stand-in "Windows ISO" turns on the unattended install + reprovisioning
          windowsIso = "${pkgs.writeText "dummy-windows.iso" "not really windows"}";
        };
      };

    };

  testScript = ''
    machine.wait_for_unit("multi-user.target")

    with subtest("firewall opens DS ports"):
        rules = machine.succeed("iptables -S nixos-fw 2>/dev/null || nft list ruleset")
        for port in ["1150", "1160", "1750"]:
            assert port in rules, f"port {port} not open:\n{rules}"

    with subtest("mDNS resolution is wired up"):
        machine.wait_for_unit("avahi-daemon.service")
        machine.succeed("grep -q mdns /etc/nsswitch.conf")

    with subtest("no Wine-era hidraw rules"):
        machine.fail("grep -rqs 'hidraw.*idVendor.*045e' /etc/udev/rules.d/")

    with subtest("fingerprint lists the source and the VM discs"):
        fp = machine.succeed("cat /etc/frc-ni/fingerprint")
        assert fp.startswith("source /nix/store/"), fp
        assert "vm-windows " in fp and "vm-provision " in fp, fp

    with subtest("roboRIO USB tether config"):
        machine.succeed("lsmod | grep -q rndis_host || modinfo rndis_host")

    with subtest("Windows VM domain is defined"):
        machine.wait_for_unit("frc-windows-define.service")
        machine.succeed("virsh dominfo frc-windows")
        machine.succeed("virsh dumpxml frc-windows | grep -q \"backend type='passt'\"")

    with subtest("first boot provisions the VM (no disk yet)"):
        machine.wait_until_succeeds("journalctl -u frc-windows-reprovision | grep -q 'disk erased'", timeout=180)
        machine.wait_until_succeeds("journalctl -u frc-windows-reprovision | grep -q 'installing Windows'", timeout=180)
        machine.succeed("test \"$(systemctl show -p ActiveState --value frc-windows-reprovision)\" = activating")
        # the guest powering off is the "install finished" signal
        machine.succeed("virsh destroy frc-windows")
        machine.wait_until_succeeds("journalctl -u frc-windows-reprovision | grep -q 'install finished'", timeout=60)
        machine.wait_until_fails("systemctl is-active --quiet frc-windows-reprovision", timeout=60)
        machine.succeed("test -f /var/lib/libvirt/images/frc-windows.qcow2")
        marker = machine.succeed("cat /var/lib/libvirt/images/frc-windows.qcow2.provisioned").strip()
        assert len(marker) == 64, marker

    with subtest("unchanged settings don't reprovision"):
        machine.succeed("systemctl restart frc-windows-define")
        machine.sleep(5)
        erased = machine.succeed("journalctl -u frc-windows-reprovision | grep -c 'disk erased'").strip()
        assert erased == "1", f"reprovisioned again ({erased} times)"

    with subtest("changed settings reprovision"):
        machine.succeed("echo old-settings > /var/lib/libvirt/images/frc-windows.qcow2.provisioned")
        machine.succeed("systemctl restart frc-windows-define")
        machine.wait_until_succeeds("test $(journalctl -u frc-windows-reprovision | grep -c 'disk erased') = 2", timeout=180)
        machine.wait_until_succeeds("test $(journalctl -u frc-windows-reprovision | grep -c 'installing Windows') = 2", timeout=180)
        machine.succeed("virsh destroy frc-windows")
        machine.wait_until_succeeds("test $(journalctl -u frc-windows-reprovision | grep -c 'install finished') = 2", timeout=60)
        machine.wait_until_succeeds(f"test \"$(cat /var/lib/libvirt/images/frc-windows.qcow2.provisioned)\" = {marker}", timeout=60)

    with subtest("VM launcher installed"):
        machine.succeed("command -v frc-windows")
  '';
}
