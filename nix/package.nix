{
  lib,
  stdenvNoCC,
  writeShellScript,
  engine,
  python3,
  bash,
  coreutils,
  findutils,
  gnugrep,
}:
let
  runtimePath = lib.makeBinPath [
    python3
    bash
    coreutils
    findutils
    gnugrep
  ];

  wrapper = writeShellScript "tanjun-desktop" ''
    export PATH="${runtimePath}:$PATH"
    # Run the linked checkout when there is one, otherwise the packaged config.
    data="''${XDG_DATA_HOME:-$HOME/.local/share}/tanjun-desktop"
    if [ ! -d "$data" ]; then
      self="$(dirname "$(readlink -f "$0")")"
      data="$self/../share/tanjun-desktop"
    fi
    exec ${lib.getExe engine} run "$@" "$data"
  '';
in
stdenvNoCC.mkDerivation {
  pname = "tanjun-desktop";
  version = "0.1.0";

  # The whole tree is copied so live additions such as init.lua are included.
  src = lib.cleanSource ../.;

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    dest="$out/share/tanjun-desktop"
    mkdir -p "$dest" "$out/bin"

    for f in *.lua; do
      if [ -e "$f" ]; then
        install -m644 "$f" "$dest/"
      fi
    done
    for d in compositors themes matugen scripts assets pam; do
      if [ -d "$d" ]; then
        cp -r "$d" "$dest/"
      fi
    done
    if [ -d "$dest/scripts" ]; then
      find "$dest/scripts" -type f -name '*.sh' -exec chmod +x {} +
      find "$dest/scripts" -type f -name '*.py' -exec chmod +x {} +
    fi
    if [ -d "$dest/compositors" ]; then
      find "$dest/compositors" -type f -name '*.sh' -exec chmod +x {} +
    fi

    install -m755 ${wrapper} "$out/bin/tanjun-desktop"

    runHook postInstall
  '';

  passthru = {
    inherit engine;
  };

  meta = {
    description = "Tanjun Desktop configuration for the bloodshell engine";
    mainProgram = "tanjun-desktop";
    platforms = lib.platforms.linux;
  };
}
