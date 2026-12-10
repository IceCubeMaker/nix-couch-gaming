# modules/games/games-tui.nix
# Open-source terminal (ncurses/text) games — actual games, as opposed to
# the ncurses novelties in terminal-toys.nix (bastet and nudoku already
# live there, so aren't repeated here) and the engines/dev tools in
# game-engines.nix. Independent toggles, all off by default.
# Options: gaming.gamesTui.*  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkEnableOption;
  cfg = config.gaming.gamesTui;

  gamePkgs = {
    nethack = pkgs.nethack; # the classic roguelike
    angband = pkgs.angband; # a long-running Tolkien-flavoured roguelike
    crawl = pkgs.crawl; # Dungeon Crawl Stone Soup, console build
    frotz = pkgs.frotz; # plays Z-machine interactive fiction (Zork and friends)
    bsdgames = pkgs.bsdgames; # the classic BSD games bundle (adventure, hangman, ...)
    greed = pkgs.greed; # a simple, addictive number-eating puzzle
    moon-buggy = pkgs.moon-buggy; # drive a buggy over the moon's craters
    vitetris = pkgs.vitetris; # a faithful terminal Tetris
    robotfindskitten = pkgs.robotfindskitten; # a Zen exploration "game"
  };
in
{
  options.gaming.gamesTui = lib.mapAttrs (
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
