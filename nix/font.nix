{ lib, stdenvNoCC }:
stdenvNoCC.mkDerivation {
  pname = "tanjun-seal-font";
  version = "1.0";

  src = ../assets/tanjun-seal.ttf;
  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    install -Dm644 "$src" "$out/share/fonts/truetype/tanjun-seal.ttf"
    runHook postInstall
  '';

  meta = {
    description = "Tanjun Seal font";
    platforms = lib.platforms.all;
  };
}
