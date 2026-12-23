# modules/console/steam-fullscreen-x11.nix
# Keeps Big Picture covering the screen under openbox. Steam drops its own
# fullscreen and shrinks to a 1280x800 window when it is brought back to the
# front or the display mode is set again (a game resetting the NVIDIA
# MetaMode, the TV at 1360x768; 2026-12-21). An openbox <fullscreen> rule
# only acts when a window first maps, so this watches instead: while Big
# Picture is the focused window and doesn't cover the screen, make it
# fullscreen again. A game in front is never touched (no focus stealing).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  guard = pkgs.writeShellScript "steam-fullscreen-x11" ''
    PATH=${
      lib.makeBinPath [
        pkgs.xdotool
        pkgs.xprop
        pkgs.wmctrl
        pkgs.gnugrep
        pkgs.gnused
        pkgs.xrandr
        pkgs.coreutils
      ]
    }
    # Covers its screen when its size is the whole X screen's or one active
    # monitor's: side-by-side monitors make the X screen wider than the one
    # monitor openbox fullscreens to, which re-toggled every 2 s otherwise.
    covers() {
      set -- $(xdotool getdisplaygeometry)
      [ "$WIDTH" = "$1" ] && [ "$HEIGHT" = "$2" ] && return 0
      # "0: +*HDMI-0 1920/509x1080/286+0+0  HDMI-0" -> "1920 1080"
      xrandr --listactivemonitors 2>/dev/null \
        | sed -n 's|^ *[0-9]*: [^ ]* \([0-9]*\)/[0-9]*x\([0-9]*\)/[0-9]*+.*|\1 \2|p' \
        | grep -qx "$WIDTH $HEIGHT"
    }
    while sleep 2; do
      w=$(xdotool getactivewindow 2>/dev/null) || continue
      [ "$(xdotool getwindowname "$w" 2>/dev/null)" = "Steam Big Picture Mode" ] || continue
      eval "$(xdotool getwindowgeometry --shell "$w" 2>/dev/null)" || continue
      covers && continue
      # Fullscreen already set but at the old size: openbox only re-fits on
      # a state change, so drop it first.
      if xprop -id "$w" _NET_WM_STATE | grep -q _NET_WM_STATE_FULLSCREEN; then
        wmctrl -i -r "$w" -b remove,fullscreen
      fi
      wmctrl -i -r "$w" -b add,fullscreen
    done
  '';
in
{
  # Part of console mode (modules/console/console.nix).
  config = lib.mkIf (config.gaming.console.enable && config.gaming.windowManager == "openbox") {
    systemd.user.services.steam-fullscreen-x11 = {
      description = "Keep Steam Big Picture fullscreen (openbox)";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      serviceConfig = {
        ExecStart = guard;
        Restart = "always";
        RestartSec = 5;
        Nice = 10;
      };
    };
  };
}
