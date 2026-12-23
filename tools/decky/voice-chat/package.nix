# The Voice Chat Decky plugin, built into the folder layout Decky loads.
{
  lib,
  stdenv,
  nodejs,
  pnpm_10,
  fetchPnpmDeps,
  pnpmConfigHook,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "decky-voice-chat";
  version = "0.1.0";
  # A local pnpm install/build leaves node_modules and dist here; keep them
  # out of the build (they are in .gitignore too).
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
    mkdir -p "$out/Voice Chat"
    cp -r dist plugin.json package.json main.py "$out/Voice Chat/"
    runHook postInstall
  '';
})
