# The Couch Settings Decky plugin, built into the folder layout Decky loads.
{
  lib,
  stdenv,
  nodejs,
  pnpm_10,
  fetchPnpmDeps,
  pnpmConfigHook,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "decky-couch-settings";
  version = "0.1.0";
  src = lib.cleanSource ./.;

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_10;
    fetcherVersion = 4;
    hash = "sha256-H1Ng+Gu9+iIcULJhUuCwBEhaL4691VsT07KGr/IRyTs=";
  };

  nativeBuildInputs = [
    nodejs
    pnpm_10
    pnpmConfigHook
  ];

  buildPhase = ''
    runHook preBuild
    pnpm exec tsc --noEmit --skipLibCheck # rollup alone does not fail on type errors
    pnpm build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/Couch Settings"
    cp -r dist plugin.json package.json main.py "$out/Couch Settings/"
    runHook postInstall
  '';
})
