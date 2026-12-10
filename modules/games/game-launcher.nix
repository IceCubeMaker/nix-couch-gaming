# modules/games/game-launcher.nix
# Game Launcher — one controller-friendly library for everything you can play: emulated ROMs, Steam
# (installed and owned) and desktop games, with cover art and hero banners drawn as real images in kitty.
# Source in tools/game-launcher/. It reads the caches the Big Picture scrapers keep (roms.json,
# steam-library.json, box art, play time), launches ROMs through bigpicture-retroarch and Steam games through
# steam:// URIs, and holds /tmp/bigpicture-game-active while a game runs so gamepad-nav (the pad -> keyboard
# daemon, gaming.controllers) stays quiet and the pad belongs to the game. The pad needs nothing else:
# the TUI is laid out for the keys gamepad-nav sends. Looks: the selected game's artwork fills the screen behind
# the UI (kitty graphics below the text), the title is real typography, the covers sit on a sliding shelf.
# Options: gaming.gameLauncher.*  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.gaming.gameLauncher;
  shell = { inherit (config.gaming) terminal; };

  pyEnv = pkgs.python3.withPackages (p: [
    p.textual
    p.pillow
  ]);
  src = ../../tools/game-launcher;

  launcher = pkgs.writeShellScriptBin "gamelauncher" ''
    export PATH="${
      lib.makeBinPath [
        pkgs.xdg-utils
        pkgs.procps
        pkgs.fontconfig
      ]
    }:$PATH"
    # the title is set in real type, rendered by the launcher itself (tools/game-launcher/look.py)
    export GAMELAUNCHER_FONT="${pkgs.inter}/share/fonts/truetype/InterVariable.ttf"
    ${lib.optionalString cfg.quitOnLaunch "export GAMELAUNCHER_QUIT_ON_LAUNCH=1"}
    exec ${pyEnv}/bin/python3 ${src}/gamelauncher.py "$@"
  '';

  # A kitty window of its own that fills the screen: the console-style way to run it from a controller.
  # On mango a *fullscreen* window loses the compositor's blur (it sits on an opaque layer, so the
  # see-through terminal background shows the wallpaper sharp), so there the window is opened normally and
  # then "maximized to the screen" instead: it fills the space under the bar and keeps its blur. Anywhere
  # else it is a plain fullscreen kitty.
  fullscreen = pkgs.writeShellScriptBin "gamelauncher-fullscreen" ''
    kitty=${pkgs.kitty}/bin/kitty
    opts="--class gamelauncher -o confirm_os_window_close=0"
    if command -v mmsg >/dev/null 2>&1 && mmsg get all-clients >/dev/null 2>&1; then
      $kitty $opts ${launcher}/bin/gamelauncher "$@" &
      pid=$!
      id=""
      for _ in $(seq 40); do
        id=$(mmsg get all-clients | ${pkgs.jq}/bin/jq -r '[.clients[] | select(.appid == "gamelauncher") | .id] | first // empty')
        [ -n "$id" ] && break
        sleep 0.25
      done
      if [ -n "$id" ]; then
        mmsg dispatch "focusid,$id" >/dev/null
        sleep 0.2
        mmsg dispatch togglemaximizescreen >/dev/null
      fi
      wait $pid
    else
      exec $kitty $opts --start-as=fullscreen ${launcher}/bin/gamelauncher "$@"
    fi
  '';

  desktopEntry = pkgs.makeDesktopItem {
    name = "gamelauncher";
    desktopName = "Game Launcher";
    comment = "Play ROMs, Steam and desktop games from one library";
    exec = "${launcher}/bin/gamelauncher";
    terminal = true;
    categories = [ "Utility" ];
  };
  fullscreenEntry = pkgs.makeDesktopItem {
    name = "gamelauncher-fullscreen";
    desktopName = "Game Launcher (fullscreen)";
    comment = "The game launcher filling the screen, for controllers";
    exec = "${fullscreen}/bin/gamelauncher-fullscreen";
    terminal = false;
    categories = [ "Utility" ];
  };
in
{
  options.gaming.gameLauncher = {
    enable =
      mkEnableOption "the Game Launcher (ROMs, Steam and desktop games, controller friendly)"
      // {
        default = false;
      };

    quitOnLaunch =
      mkEnableOption "closing the launcher when a game starts (otherwise it stays open behind the game)"
      // {
        default = false;
      };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [
      launcher
    ]
    ++ lib.optionals (shell.terminal == "kitty") [
      fullscreen
      fullscreenEntry
    ]
    ++ [ desktopEntry ];
  };
}
