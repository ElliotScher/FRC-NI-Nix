{
  lib,
  stdenvNoCC,
  binutils,
  gnutar,
  cabextract,
  unzip,
  feed,
  versionData,
}:
let
  v = versionData;
  r = v.roborio2;
in
# The roboRIO 2.0 SD card image (zipped), pulled straight out of the FRC
# Utilities MSI cabinet. No Wine and no Imaging Tool needed.
if r == null then
  null
else
  stdenvNoCC.mkDerivation {
    pname = "frc-roborio2-sd-image";
    version = toString v.year;

    nativeBuildInputs = [
      binutils
      gnutar
      cabextract
      unzip
    ];

    preferLocalBuild = true;

    buildCommand = ''
      shopt -s nullglob
      pkgs=( ${feed}/pool/${r.utilitiesPackage}_*.nipkg )
      [ ''${#pkgs[@]} -eq 1 ] || { echo "expected one ${r.utilitiesPackage} nipkg, got: ''${pkgs[*]}"; exit 1; }
      mkdir work && cd work
      ar x "''${pkgs[0]}"
      tar xf data.tar.*
      cabs=( $(find . -iname '*.cab' ! -iname '*_mft.cab') )
      for c in "''${cabs[@]}"; do
        cabextract -q -F ${lib.escapeShellArg r.cabKey} "$c" || true
      done
      [ -f ${lib.escapeShellArg r.cabKey} ] || { echo "cab member ${r.cabKey} not found"; exit 1; }
      unzip -l ${lib.escapeShellArg r.cabKey} | grep -qi '\.img$' || { echo "zip has no .img"; exit 1; }
      install -Dm444 ${lib.escapeShellArg r.cabKey} $out/share/frc-ni/${r.fileName}
    '';

    passthru.imageZip = "share/frc-ni/${r.fileName}";

    meta = {
      description = "roboRIO 2.0 SD card image from the NI FRC ${toString v.year} Game Tools";
      license = lib.licenses.unfree;
      platforms = lib.platforms.all;
      frcNi = true;
    };
  }
