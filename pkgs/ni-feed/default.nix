{
  lib,
  stdenvNoCC,
  p7zip,
  iso,
}:
# The ISO's NIPM feed (feeds/ + pool/), unpacked without a loop mount.
stdenvNoCC.mkDerivation {
  name = lib.removeSuffix ".iso" iso.name + "-feed";
  nativeBuildInputs = [ p7zip ];
  preferLocalBuild = true;
  buildCommand = ''
    mkdir -p $out
    7z x -y -o$out ${iso} feeds pool >/dev/null
    test -d $out/feeds && test -d $out/pool
  '';
  meta = iso.meta // {
    description = "Unpacked NIPM feed from ${iso.name}";
  };
}
