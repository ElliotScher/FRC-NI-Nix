{
  lib,
  python3,
  gnutar,
  zstd,
  makeWrapper,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "nipkg-tools";
  version = "0.1.0";

  src = ./nipkg_tools.py;
  dontUnpack = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/libexec/nipkg_tools.py
    makeWrapper ${lib.getExe python3} $out/bin/nipkg-tools \
      --add-flags "-I $out/libexec/nipkg_tools.py" \
      --prefix PATH : ${
        lib.makeBinPath [
          gnutar
          zstd
        ]
      }
    runHook postInstall
  '';

  meta = {
    description = "Inspect and unpack NI Package Manager (.nipkg) feeds without NIPM";
    license = lib.licenses.mit;
    mainProgram = "nipkg-tools";
    platforms = lib.platforms.all;
  };
}
