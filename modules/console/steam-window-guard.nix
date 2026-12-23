# modules/console/steam-window-guard.nix
# Remaps Steam windows (Big Picture, mainly) that mango 0.18 maps on the X
# side but never shows, and returns focus to Big Picture when a game closes.
# See lua/steam/steam-window-guard.lua for the why.
# On with console mode under mango (gaming.console.enable and
# gaming.windowManager = "mango"); no option of its own. To put Big Picture
# and games on one particular screen, set this unit's environment.STEAM_SCREEN
# to its EDID model (per machine, so from machine/local.nix).
{
  config,
  lib,
  pkgs,
  ...
}:

{
  # Part of console mode (modules/console/console.nix).
  config = lib.mkIf (config.gaming.console.enable && config.gaming.windowManager == "mango") {
    systemd.user.services.steam-window-guard = {
      description = "Show Steam windows mango missed (invisible Big Picture)";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      environment = {
        XWININFO = "${pkgs.xwininfo}/bin/xwininfo";
        XDOTOOL = "${pkgs.xdotool}/bin/xdotool";
        MMSG = "/run/current-system/sw/bin/mmsg";
        WLR_RANDR = "${pkgs.wlr-randr}/bin/wlr-randr";
      };
      path = [ pkgs.coreutils ];
      serviceConfig = {
        ExecStart = "${pkgs.lua5_4}/bin/lua ${../../lua/steam/steam-window-guard.lua}";
        Restart = "always";
        RestartSec = 5;
        Nice = 10;
      };
    };
  };
}
