{
  lib,
  writeShellApplication,
  coreutils,
  util-linux,
  unzip,
  roborio2Image,
}:
if roborio2Image == null then
  null
else
  writeShellApplication {
    name = "frc-flash-roborio2";
    runtimeInputs = [
      coreutils
      util-linux
      unzip
    ];
    text = ''
      zip=${roborio2Image}/${roborio2Image.imageZip}
      yes=0
      dev=""
      for a in "$@"; do
        case "$a" in
          -y|--yes) yes=1 ;;
          -h|--help)
            echo "usage: frc-flash-roborio2 [--yes] /dev/sdX"
            echo "Writes $(basename "$zip") to an SD card for a roboRIO 2.0."
            exit 0 ;;
          *) dev="$a" ;;
        esac
      done
      [ -n "$dev" ] || { echo "usage: frc-flash-roborio2 [--yes] /dev/sdX" >&2; exit 2; }
      [ -b "$dev" ] || { echo "$dev is not a block device" >&2; exit 1; }
      [ "$(lsblk -dno TYPE "$dev")" = disk ] || { echo "$dev is a partition; pass the whole disk (e.g. /dev/sdb)" >&2; exit 1; }
      if lsblk -no MOUNTPOINTS "$dev" | grep -q .; then
        echo "$dev has mounted partitions; unmount them first:" >&2
        lsblk -o NAME,MOUNTPOINTS "$dev" >&2
        exit 1
      fi

      entry="$(unzip -Z1 "$zip" | grep -i '\.img$' | head -1)"
      img_size="$(unzip -Zl "$zip" "$entry" | awk 'NR==1{print $4}')"
      dev_size="$(lsblk -bdno SIZE "$dev")"
      if [ -n "$img_size" ] && [ "$dev_size" -lt "$img_size" ]; then
        echo "$dev ($dev_size bytes) is smaller than the image ($img_size bytes)" >&2
        exit 1
      fi

      echo "Image : $entry"
      echo "Target: $dev  $(lsblk -dno SIZE,TRAN,MODEL "$dev")"
      if [ "$(lsblk -dno RM "$dev")" != 1 ]; then
        echo "WARNING: $dev is not marked removable."
      fi
      if [ "$yes" != 1 ]; then
        read -r -p "This ERASES $dev. Type the device path again to continue: " confirm
        [ "$confirm" = "$dev" ] || { echo "aborted"; exit 1; }
      fi

      unzip -p "$zip" "$entry" | dd of="$dev" bs=4M conv=fsync oflag=direct status=progress
      sync
      echo
      echo "Done. Put the card in the roboRIO 2.0, power it on, then set the team number"
      echo "with the roboRIO Team Number Setter (frc-nix: roborioteamnumbersetter)."
    '';
    meta = {
      description = "Write the roboRIO 2.0 SD image to a card";
      license = lib.licenses.unfree;
      frcNi = true;
    };
  }
