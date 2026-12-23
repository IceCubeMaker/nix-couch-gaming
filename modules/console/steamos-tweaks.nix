# modules/console/steamos-tweaks.nix
# Small things SteamOS does for games that this box was missing (2026-11-05).
# Part of console mode (gaming.console.enable).
#
# (ntsync, which used to be here, is loaded for every Steam setup by
# modules/core/gaming.nix now.)
# - pactl in Steam's FHS env: Big Picture's audio output picker shells out to
#   it, and the journal had "sh: line 1: pactl: command not found".
{
  config,
  lib,
  pkgs,
  ...
}:
{
  # Part of console mode (modules/console/console.nix).
  config = lib.mkIf config.gaming.console.enable {
    programs.steam.extraPackages = [ pkgs.pulseaudio ];
  };
}
