# frc-ni-update SEASON ISO_YEAR VERSION [--out versions/]
#
#   frc-ni-update 2025 2025 25.0.1
#
# Prefetches NI's offline Game Tools ISO, works out the root packages, the
# FRC Utilities package and the roboRIO 2 SD image's cab key, and writes
# versions/<SEASON>.json. ISO_YEAR is the year in NI's file name, which can
# differ from the season (the 20.0.1 ISO is ni-frc-2020-* but holds the 2021
# season).

usage() { echo "usage: frc-ni-update SEASON ISO_YEAR VERSION [--out DIR]" >&2; exit 2; }
[ "$#" -ge 3 ] || usage
season=$1; iso_year=$2; version=$3; shift 3
out=versions
while [ "$#" -gt 0 ]; do
  case "$1" in
    --out) out=$2; shift 2 ;;
    *) usage ;;
  esac
done

name="ni-frc-${iso_year}-game-tools_${version}_offline.iso"
url="https://download.ni.com/support/nipkg/products/ni-f/ni-frc-${iso_year}-game-tools/${version%.*}/offline/${name}"

echo "==> checking $url" >&2
curl -sfIL "$url" >/dev/null || { echo "not found on NI's server: $url" >&2; exit 1; }

echo "==> prefetching (1-2 GB)" >&2
mapfile -t pf < <(nix-prefetch-url --type sha256 --name "$name" --print-path "$url")
hash=$(nix hash convert --hash-algo sha256 --to sri "${pf[0]}")
iso=${pf[1]}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
7z x -y -o"$work/iso" "$iso" feeds pool >/dev/null

list=$(nipkg-tools list "$work/iso")
ds=$(cut -f1 <<<"$list" | grep -E '^ni-frc(-[0-9]{4})?-driver-station$' | head -1)
util=$(cut -f1 <<<"$list" | grep -E '^ni-frc-.*utilities$' | head -1)
[ -n "$ds" ] && [ -n "$util" ] || { echo "could not find DS/utilities packages:" >&2; cut -f1 <<<"$list" | grep frc >&2; exit 1; }
echo "==> driver station: $ds   utilities: $util" >&2

mkdir "$work/u"
( cd "$work/u" && ar x "$work"/iso/pool/"${util}"_*.nipkg && tar xf data.tar.* )
msi=$(find "$work/u" -iname '*.msi' | head -1)
files=$(msiinfo export "$msi" File | tr -d '\r')
rio2=$(awk -F'\t' '$3 ~ /roboRIO2_.*\.img\.zip$/ {print $1 "\t" $3}' <<<"$files" | head -1)
lvdir=$(msiinfo export "$msi" Directory | tr -d '\r' | awk -F'\t' '$1 ~ /^LV20[0-9][0-9]DIR$/ {print $1}' | head -1)
lvyear=${lvdir#LV}; lvyear=${lvyear%DIR}
[ -n "$lvyear" ] || lvyear=$(sed -nE 's/.*labview-(20[0-9]{2}).*/\1/p' <<<"$util" | head -1)

if [ -n "$rio2" ]; then
  key=$(cut -f1 <<<"$rio2"); fn=$(cut -f2 <<<"$rio2"); fn=${fn#*|}
  rio2json=$(jq -n --arg u "$util" --arg k "$key" --arg f "$fn" '{utilitiesPackage:$u, cabKey:$k, fileName:$f}')
else
  rio2json=null
fi

# shellcheck disable=SC1003 # a Windows path ending in a backslash, not an escape
PF='C:\Program Files (x86)\'
mkdir -p "$out"
jq -n \
  --argjson year "$season" --arg isoName "$name" --arg version "$version" \
  --arg url "$url" --arg hash "$hash" --arg ds "$ds" --arg util "$util" \
  --arg pf "$PF" --arg lv "$lvyear" --argjson rio2 "$rio2json" '
{
  year: $year, isoName: $isoName, version: $version, url: $url, hash: $hash,
  wine: "wineWow64Packages.stable", winVersion: "win10",
  roots: [$ds, $util], exclude: [], skipExecutes: [],
  apps: {
    driverStation: {pname: "frc-driver-station", name: "FRC Driver Station", exe: ($pf + "FRC Driver Station\\DriverStation.exe")},
    logViewer: {pname: "frc-ds-log-viewer", name: "FRC Driver Station Log Viewer", exe: ($pf + "FRC Driver Station\\DS_LogFileViewer.exe")},
    dashboard: {pname: "frc-labview-dashboard", name: "FRC LabVIEW Dashboard", exe: ($pf + "FRC Dashboard\\Dashboard.exe")},
    imagingTool: {pname: "roborio-imaging-tool", name: "roboRIO Imaging Tool", exe: ($pf + "National Instruments\\LabVIEW " + $lv + "\\project\\roboRIO Tool\\roboRIO_ImagingTool.exe")}
  },
  roborio2: $rio2,
  status: "untested"
}' > "$out/$season.json"

echo "==> wrote $out/$season.json" >&2
