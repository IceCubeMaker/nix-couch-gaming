# The Bluetooth Decky plugin, built into the folder layout Decky loads.
{
  lib,
  stdenv,
  nodejs,
  pnpm_10,
  fetchPnpmDeps,
  pnpmConfigHook,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "decky-bluetooth";
  version = "0.1.0";
  src = lib.cleanSourceWith {
    src = ./.;
    filter = path: type: lib.cleanSourceFilter path type
      && baseNameOf path != "node_modules"
      && baseNameOf path != "dist";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_10;
    fetcherVersion = 4;
    hash = "sha256-gB8+arf74XGegF5W9cbNAjIWJTDotTjcUuHYTDDubvM=";
  };

  nativeBuildInputs = [
    nodejs
    pnpm_10
    pnpmConfigHook
  ];

  buildPhase = ''
    runHook preBuild
    pnpm exec tsc --noEmit --skipLibCheck
    pnpm build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/Couch Bluetooth"
    cp -r dist plugin.json package.json main.py "$out/Couch Bluetooth/"
    runHook postInstall
  '';
})
