# modules/console/steamos-tweaks.nix
# Small things SteamOS does for games that this box was missing (2026-11-05).
#
# - ntsync (now loaded for any Steam setup, modules/core/gaming.nix): Wine/Proton's in-kernel NT sync objects. SteamOS ships it and
#   Proton 10+/Experimental use /dev/ntsync whenever it exists (Steam's log
#   showed "fsync: up and running", the older fallback). The module is built
#   into this kernel (6.18) but never loaded, so there was no /dev/ntsync.
#   Meant to be unprivileged; the kernel creates it root-only.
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
