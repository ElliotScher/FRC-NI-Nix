{
  lib,
  fetchurl,
  versionData,
}:
# The offline FRC Game Tools ISO, as published on NI's public download server.
(fetchurl {
  name = "ni-frc-${toString versionData.year}-game-tools_${versionData.version}_offline.iso";
  url = versionData.url;
  hash = versionData.hash;
  # These are 1.2-1.9 GB; never try to substitute them from a binary cache.
  preferLocalBuild = true;
}).overrideAttrs
  (old: {
    meta = (old.meta or { }) // {
      description = "NI FRC ${toString versionData.year} Game Tools offline installer ISO";
      homepage = "https://www.ni.com/en/support/downloads/drivers/download.frc-game-tools.html";
      license = lib.licenses.unfree;
      frcNi = true;
    };
  })
