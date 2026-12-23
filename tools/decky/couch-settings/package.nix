# The Couch Settings Decky plugin, built into the folder layout Decky loads.
{
  lib,
  stdenv,
  nodejs,
  pnpm_10,
  fetchPnpmDeps,
  pnpmConfigHook,
  # Steam appids whose buttons map by position on Nintendo controllers
  # (gaming.decky.positionalButtonApps)
  positionalApps ? [ ],
  # Steam appid ROM tiles start through for Remote Play Together
  # (gaming.playTogether.donorAppId), or null
  playTogetherDonor ? null,
  # One Steam collection per shortcut label
  # (gaming.decky.couchSettings.platformCollections)
  platformCollections ? false,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "decky-couch-settings";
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
    mkdir -p "$out/Couch Settings"
    cp -r dist plugin.json package.json main.py "$out/Couch Settings/"
    echo ${lib.escapeShellArg (builtins.toJSON {
      positional_apps = positionalApps;
      play_together_donor = playTogetherDonor;
      platform_collections = platformCollections;
    })} > "$out/Couch Settings/config.json"
    runHook postInstall
  '';
})
