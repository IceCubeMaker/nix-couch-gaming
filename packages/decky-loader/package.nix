# Decky Loader, a plugin loader for Steam's Big Picture / Game Mode UI.
# From Jovian-NixOS (pkgs/decky-loader, MIT, github.com/Jovian-Experiments/Jovian-NixOS).
{
  lib,
  fetchFromGitHub,
  nodejs,
  pnpm_11,
  fetchPnpmDeps,
  pnpmConfigHook,
  python3,
  coreutils,
  psmisc,
}:
python3.pkgs.buildPythonPackage (finalAttrs: {
  pname = "decky-loader";
  version = "3.3.1";

  src = fetchFromGitHub {
    owner = "SteamDeckHomebrew";
    repo = "decky-loader";
    rev = "v${finalAttrs.version}";
    hash = "sha256-Dm/O4ChRH3qKisJXdhiByTMOf4AfvBoEL8xroJ737tU=";
  };

  pnpmDeps = fetchPnpmDeps {
    fetcherVersion = 4;
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_11;
    sourceRoot = "${finalAttrs.src.name}/frontend";
    hash = "sha256-8vD7fInV+x3REDdlMXhZle8fRtqptOdEc0rPRKH2zLg=";
  };

  pyproject = true;

  pnpmRoot = "frontend";

  nativeBuildInputs = [
    nodejs
    pnpm_11
    pnpmConfigHook
  ];

  preBuild = ''
    cd frontend
    pnpm build
    cd ../backend
  '';

  build-system = with python3.pkgs; [
    poetry-core
    poetry-dynamic-versioning
  ];

  dependencies = with python3.pkgs; [
    aiohttp
    aiohttp-cors
    aiohttp-jinja2
    certifi
    multidict
    packaging
    setproctitle
    watchdog
  ];

  makeWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [
      coreutils
      psmisc
    ])
  ];

  pythonRelaxDeps = [
    "aiohttp-cors"
    "packaging"
    "watchdog"
  ];

  passthru.python = python3;

  meta = with lib; {
    description = "A plugin loader for the Steam Deck";
    homepage = "https://github.com/SteamDeckHomebrew/decky-loader";
    platforms = platforms.linux;
    license = licenses.gpl2Only;
  };
})
