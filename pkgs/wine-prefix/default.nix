{
  lib,
  stdenvNoCC,
  fetchurl,
  xvfb-run,
  python3,
  binutils,
  gnutar,
  feed,
  wine,
  nipkg-tools,
  versionData,
}:
let
  v = versionData;

  # The NI DS (LabVIEW .NET interop) needs the real .NET Framework; wine-mono
  # crashes in NationalInstruments.LabVIEW*.dll. Under Wine, .NET 4.8 only
  # installs on top of .NET 4.0 (which provides mscoree.dll), in a Windows 7
  # prefix, with mscoree set to native -- the same recipe winetricks uses.
  dotnet40 = fetchurl {
    url = "https://download.microsoft.com/download/9/5/A/95A9616B-7A37-4AF6-BC36-D6EA96C8DAAE/dotNetFx40_Full_x86_x64.exe";
    hash = "sha256-ZeBkJY8uQYgWswT2Rv+eh68QHkyVUqsGS7dNKBw4ZZ8=";
  };

  # NI's own .NET package is installed by the steps below instead of by
  # nipkg-tools (its installer is a silent no-op in a Windows 10 prefix).
  dotnetPackage = "ni-msdotnet4x";

  # NI package names are plain tokens, so a space-separated list is safe to word-split.
  args = lib.concatStringsSep " " (
    v.roots
    ++ lib.concatMap (e: [
      "--exclude"
      e
    ]) ((v.exclude or [ ]) ++ [ dotnetPackage ])
    ++ lib.concatMap (e: [
      "--skip-execute"
      e
    ]) (v.skipExecutes or [ ])
  );
in
# A Wine prefix with the year's NI packages installed by replaying NIPM's
# `wininst` steps (msiexec /qn per MSI, in dependency order). Read-only in the
# store; frc-ni-app copies it into $XDG_DATA_HOME on first launch.
stdenvNoCC.mkDerivation {
  name = "ni-frc-${toString v.year}-wine-prefix";

  nativeBuildInputs = [
    wine
    xvfb-run
    nipkg-tools
    python3
    binutils
    gnutar
  ];

  # ~2.5 GB of output that is cheap to rebuild from the (already local) ISO.
  preferLocalBuild = true;
  allowSubstitutes = false;

  buildCommand = ''
    export HOME=$TMPDIR
    # Wine refuses to create a prefix whose parent it doesn't own (/nix/store),
    # so build in $TMPDIR and move it into $out at the end.
    export WINEPREFIX=$TMPDIR/prefix WINEARCH=win64 WINEDEBUG=-all
    mkdir -p $TMPDIR/logs $TMPDIR/ndp

    # .NET 4.x offline installer shipped in NI's package
    shopt -s nullglob nocaseglob
    dn=( ${feed}/pool/${dotnetPackage}_*.nipkg )
    if [ ''${#dn[@]} -eq 1 ]; then
      (cd $TMPDIR/ndp && ar x "''${dn[0]}" && tar xf data.tar.*)
    fi
    ndp=( $TMPDIR/ndp/ndp4*.exe )

    cat > $TMPDIR/steps.sh <<'EOF'
    set -e
    # no Mono/Gecko download prompts during first boot
    WINEDLLOVERRIDES="mscoree,mshtml=" wineboot -i
    wineserver -w
    # never write .desktop files / MIME associations into anyone's $HOME
    wine reg add 'HKCU\Software\Wine\DllOverrides' /v winemenubuilder.exe /d "" /f
    wine reg add 'HKCU\Software\Wine\DllOverrides' /v mshtml /d "" /f

    winecfg /v win7
    wineserver -w
    echo "== .NET 4.0"
    wine "$DOTNET40" /q /c:"install.exe /q" || echo "dotnet40 rc=$?"
    wineserver -w
    wine reg add 'HKCU\Software\Wine\DllOverrides' /v mscoree /d native /f
    if [ -n "$NDP" ]; then
      echo "== $(basename "$NDP")"
      wine "$NDP" /q /norestart || echo "ndp rc=$?"
      wineserver -w
    fi

    # NI MSIs have LaunchConditions on Windows 10+
    winecfg /v "$WINVER"
    wineserver -w
    nipkg-tools install "$NI_FEED" $NI_ARGS \
      --keep-going --timeout 1200 \
      --log "$NI_LOGS/install.log" --report "$NI_LOGS/report.json"
    wineserver -w
    EOF

    DOTNET40=${dotnet40} NDP="''${ndp[0]:-}" WINVER=${v.winVersion or "win10"} \
      NI_FEED=${feed} NI_ARGS=${lib.escapeShellArg args} NI_LOGS=$TMPDIR/logs \
      xvfb-run -a bash $TMPDIR/steps.sh 2>&1 | tee $TMPDIR/logs/build.log
    wineserver -k || true
    mv $WINEPREFIX $out

    # .NET must really be there: mscoree.dll must be Microsoft's, not Wine's stub
    for d in system32 syswow64; do
      if LC_ALL=C grep -aq 'Wine builtin DLL' $out/drive_c/windows/$d/mscoree.dll; then
        echo "FAILED: .NET Framework did not install ($d/mscoree.dll is Wine's stub)" >&2
        exit 1
      fi
    done

    # Fail loudly if any MSI genuinely failed (194 is a benign post-install code; see nipkg-tools).
    python3 -I - $TMPDIR/logs/report.json <<'EOF'
    import json, sys
    bad = [r for r in json.load(open(sys.argv[1])) if r["status"] == "failed"]
    for r in bad:
        print("FAILED:", r["name"], r.get("codes"), file=sys.stderr)
    sys.exit(1 if bad else 0)
    EOF

    mkdir -p $out/.frc-ni
    cp $TMPDIR/logs/* $out/.frc-ni/
    echo ${toString v.year} > $out/.frc-ni/year
    # The launcher links the real user's profile to this one so HKCU paths stay valid.
    id -un > $out/.frc-ni/build-user
  '';

  passthru = {
    inherit wine dotnet40;
    versionData = v;
  };

  meta = {
    description = "Wine prefix with the NI FRC ${toString v.year} Game Tools installed";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    frcNi = true;
  };
}
