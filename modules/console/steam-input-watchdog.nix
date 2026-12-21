# modules/console/steam-input-watchdog.nix
# Watches for Steam Input producing no virtual gamepads while Steam is up (the
# client's game-stream asserts leave Big Picture focused but dead to the pad) and
# restarts the Big Picture unit so the controller works again by itself.
{
  config,
  lib,
  pkgs,
  ...
}:

{
  # Part of console mode (modules/console/console.nix); the pads Steam creates are
  # what every tile's input depends on.
  config = lib.mkIf (config.gaming.console.enable && config.gaming.windowManager == "openbox") {
    systemd.user.services.steam-input-watchdog = {
      description = "Restart Steam when its gamepad server stops creating virtual pads";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [
        "graphical-session.target"
        "steam-bigpicture-autostart.service"
      ];
      environment = {
        SYSTEMCTL = "${pkgs.systemd}/bin/systemctl";
        PKILL = "${pkgs.procps}/bin/pkill";
        PGREP = "${pkgs.procps}/bin/pgrep";
        SLEEP = "${pkgs.coreutils}/bin/sleep";
        STEAM_UNIT = "steam-bigpicture-autostart.service";
      };
      serviceConfig = {
        ExecStart = "${pkgs.lua5_4}/bin/lua ${../../lua/steam/steam-input-watchdog.lua}";
        Restart = "always";
        RestartSec = 15;
        Nice = 10;
      };
    };
  };
}
