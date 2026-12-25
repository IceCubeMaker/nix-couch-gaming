# WideMelon (a melonDS fork that draws DS games in widescreen) with
# multiplayer.patch: right-stick stylus, rounded models, cel shading, sun
# shadows, rim light, redrawn textures, in-between pictures, handing the game's
# state over. Every look is an environment switch, off by default; the ones used
# are in scripts/split-screen/split-screen.py (SOLO_LOOK).
{
  melonds,
  fetchFromGitHub,
  qt6,
  curl,
  faad2,
  enet,
  libarchive,
  zstd,
  nodejs,
}:

melonds.overrideAttrs (old: {
  pname = "widemelon";
  version = "1.0.4";
  src = fetchFromGitHub {
    owner = "Dusknight4";
    repo = "widemelon";
    rev = "07ca2ad3cf396fe677d2c98c4df029df2808496b";
    hash = "sha256-ICjEm8x09EhvhpFWyPKec6S+dZP5za34Pqsg1updPd4=";
  };
  patches = [ ./multiplayer.patch ];
  buildInputs = (old.buildInputs or [ ]) ++ [
    qt6.qtsvg
    qt6.qtwebsockets
    curl
    faad2
    enet
    libarchive
    zstd
  ];
  nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ nodejs ];
  hardeningDisable = [ "format" ]; # HgWatch.h passes fixed strings as formats
  doCheck = false;
  doInstallCheck = false;
})
