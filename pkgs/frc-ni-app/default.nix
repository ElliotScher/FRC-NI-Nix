{
  lib,
  stdenvNoCC,
  writeShellApplication,
  makeDesktopItem,
  copyDesktopItems,
  icoutils,
  coreutils,
  wine,
  prefix,
  versionData,
}:
/**
  mkNiApp: a launcher for one Windows program inside the year's Wine prefix.

  On first run (or after the base prefix changes) the read-only store prefix
  is copied to ''${XDG_DATA_HOME}/frc-ni/<year>/prefix. DS settings and logs
  (C:\Users\Public\Documents\FRC) live in ''${XDG_DATA_HOME}/frc-ni/<year>/userdata
  and survive prefix upgrades.

  With exe = null you get a shell (or command) with WINEPREFIX exported.
*/
{
  pname,
  humanName,
  exe,
  icon ? null,
}:
let
  year = toString versionData.year;

  launcher = writeShellApplication {
    name = pname;
    runtimeInputs = [
      wine
      coreutils
    ];
    text = ''
      year=${year}
      base=${prefix}
      root="''${FRC_NI_HOME:-''${XDG_DATA_HOME:-$HOME/.local/share}/frc-ni}/$year"
      export WINEPREFIX="$root/prefix"
      stamp="$WINEPREFIX/.frc-ni-base"

      mkdir -p "$root/userdata"

      if [ ! -e "$stamp" ] || [ "$(cat "$stamp")" != "$base" ]; then
        echo "frc-ni: setting up the $year Wine prefix in $WINEPREFIX (one-time copy, ~2 GB)..." >&2
        if [ -d "$WINEPREFIX" ]; then wineserver -k 2>/dev/null || true; fi
        tmp="$root/prefix.new"
        rm -rf "$tmp"
        cp -a --reflink=auto "$base" "$tmp"
        chmod -R u+w "$tmp"
        rm -rf "$WINEPREFIX"
        mv "$tmp" "$WINEPREFIX"
        echo "$base" > "$stamp"
      fi

      # The prefix was built as the Nix build user; point this user's profile at
      # that one so the HKCU shell-folder paths written during the build stay valid.
      builduser="$(cat "$WINEPREFIX/.frc-ni/build-user" 2>/dev/null || true)"
      me="$(id -un)"
      if [ -n "$builduser" ] && [ "$builduser" != "$me" ] && [ ! -e "$WINEPREFIX/drive_c/users/$me" ]; then
        ln -s "$builduser" "$WINEPREFIX/drive_c/users/$me"
      fi

      # Keep DS settings/logs outside the (replaceable) prefix.
      pub="$WINEPREFIX/drive_c/users/Public/Documents/FRC"
      if [ ! -L "$pub" ]; then
        mkdir -p "$(dirname "$pub")"
        if [ -d "$pub" ]; then
          cp -an "$pub/." "$root/userdata/"
          rm -rf "$pub"
        fi
        ln -s "$root/userdata" "$pub"
      fi

      export WINEDEBUG="''${WINEDEBUG:--all}"
      ${
        if exe == null then
          ''
            echo "frc-ni: WINEPREFIX=$WINEPREFIX" >&2
            if [ "$#" -gt 0 ]; then exec "$@"; else exec "''${SHELL:-bash}"; fi
          ''
        else
          ''
            exe=${lib.escapeShellArg exe}
            unix_exe="$(winepath -u "$exe" 2>/dev/null)"
            cd "$(dirname "$unix_exe")"
            exec wine "$exe" "$@"
          ''
      }
    '';
  };
in
stdenvNoCC.mkDerivation {
  pname = "${pname}-${year}";
  version = versionData.version;

  dontUnpack = true;
  nativeBuildInputs = [
    copyDesktopItems
  ]
  ++ lib.optional (exe != null) icoutils;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin
    ln -s ${lib.getExe launcher} $out/bin/${pname}
    ${lib.optionalString (exe != null) ''
      # Pull the program icon out of the .exe (best effort).
      win=${lib.escapeShellArg exe}
      rel="''${win#C:\\}"
      src="${prefix}/drive_c/$(printf '%s' "$rel" | tr '\\' '/')"
      if [ -f "$src" ] && wrestool -x -t 14 "$src" > icon.ico 2>/dev/null && [ -s icon.ico ]; then
        icotool -x icon.ico -o . 2>/dev/null || true
        best=$(ls -S *.png 2>/dev/null | head -1 || true)
        if [ -n "$best" ]; then install -Dm444 "$best" $out/share/pixmaps/${pname}.png; fi
      fi
    ''}
    runHook postInstall
  '';

  desktopItems = lib.optional (exe != null) (makeDesktopItem {
    name = pname;
    desktopName = "${humanName} (${year})";
    exec = pname;
    icon = pname;
    categories = [
      "Development"
      "Education"
    ];
  });

  passthru = { inherit launcher prefix; };

  meta = {
    description = "${humanName} from the NI FRC ${year} Game Tools, run under Wine";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = pname;
    frcNi = true;
  };
}
