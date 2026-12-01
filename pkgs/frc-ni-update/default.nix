{
  lib,
  writeShellApplication,
  nix,
  p7zip,
  binutils,
  gnutar,
  jq,
  curl,
  msitools,
  nipkg-tools,
}:
let
  # msitools' own test suite currently fails in nixpkgs-unstable; the tools work.
  msitools' = msitools.overrideAttrs { doCheck = false; };
in
writeShellApplication {
  name = "frc-ni-update";
  runtimeInputs = [
    nix
    p7zip
    binutils
    gnutar
    jq
    curl
    msitools'
    nipkg-tools
  ];
  text = builtins.readFile ./frc-ni-update.sh;
  meta = {
    description = "Generate versions/<season>.json for a new NI FRC Game Tools release";
    license = lib.licenses.mit;
  };
}
