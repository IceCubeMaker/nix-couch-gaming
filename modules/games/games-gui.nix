# modules/games/games-gui.nix
# Open-source graphical games — strategy, racing, RPGs, shooters and the
# like. Independent toggles, all off by default. Distinct from gaming.nix
# (stores/launchers like Steam and Heroic, which install other people's
# games) and game-engines.nix (engines and dev tools) — these are actual,
# complete, open-source games in their own right.
# Options: gaming.gamesGui.*  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkEnableOption;
  cfg = config.gaming.gamesGui;

  gamePkgs = {
    zeroAD = pkgs._0ad; # "0 A.D." — a historical real-time strategy game
    openttd = pkgs.openttd; # the Transport Tycoon Deluxe remake
    freeciv = pkgs.freeciv; # a Civilization-like 4X strategy game
    wesnoth = pkgs.wesnoth; # The Battle for Wesnoth, turn-based tactics/RPG
    supertux = pkgs.supertux; # a Super Mario-like 2D platformer
    supertuxkart = pkgs.supertuxkart; # a Mario Kart-like 3D kart racer
    xonotic = pkgs.xonotic; # a fast-paced arena FPS
    warzone2100 = pkgs.warzone2100; # a 3D real-time strategy game
    luanti = pkgs.luanti; # a Minecraft-like voxel sandbox (formerly Minetest)
    hedgewars = pkgs.hedgewars; # a Worms-like turn-based artillery game
    teeworlds = pkgs.teeworlds; # a fast 2D multiplayer platformer/shooter
    mindustry = pkgs.mindustry; # a factory-building tower-defense hybrid
    veloren = pkgs.veloren; # a voxel open-world action RPG
    extremetuxracer = pkgs.extremetuxracer; # Tux racing down snowy slopes
    armagetronad = pkgs.armagetronad; # a 3D Tron-style lightcycle game
    naev = pkgs.naev; # a 2D space trading and combat game
    endless-sky = pkgs.endless-sky; # a 2D space trading/exploration game, Escape Velocity-like
    frozen-bubble = pkgs.frozen-bubble; # a colourful bubble-popping puzzle game
    pysolfc = pkgs.pysolfc; # a huge collection of solitaire card games
    osuLazer = pkgs.osu-lazer-bin; # osu!lazer rhythm game — official AppImage, so online scores/multiplayer work (source build can't)
  };
in
{
  options.gaming.gamesGui = lib.mapAttrs (
    name: _pkg:
    (mkEnableOption name)
    // {
      default = false;
    }
  ) gamePkgs;

  config = {
    environment.systemPackages = lib.concatLists (
      lib.mapAttrsToList (name: pkg: lib.optional (cfg.${name}) pkg) gamePkgs
    );
  };
}
