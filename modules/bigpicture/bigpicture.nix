# modules/bigpicture/bigpicture.nix
# Big Picture — the console-style game launcher, now with a terminal frontend.
#
# The archived version was a single `custom.tools.bigpicture.enable` switch over
# a Quickshell/QML shell, ~66 systemd units and ~47 wrappers: turning it off was
# all-or-nothing. This module keeps the same data layer (the Lua scrapers write
# ~/.cache/bigpicture/*.json exactly as before) but replaces the QML frontend
# with a TUI and exposes every part as its own toggle, so the Setup Manager can
# enable/disable them individually.
#
# Options: gaming.bigpicture.*  — gaming / "Big Picture"
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib)
    mkIf
    mkEnableOption
    mkOption
    types
    ;
  cfg = config.gaming.bigpicture;
  shell = { inherit (config.gaming) terminal; };

  lua = pkgs.lua5_3;
  luaDir = ../../lua;

  # Same "how do I tell this terminal to run a command" mapping
  # gaming/bigpicture/kiosk.nix's own runInTerminal uses, imported from
  # ./terminal-runner.nix; this module (unlike that one) needs the
  # *unwrapped* command as a single string for a .desktop Exec= line.
  terminalRunner = import ./terminal-runner.nix { inherit pkgs shell; };
  terminalPkg = terminalRunner.terminalPkg;
  runInTerminal = terminalRunner.runInTerminal;

  # Section tabs the TUI shows, in order. `games` is always on: a launcher with
  # no library is broken, the same rule the QML shell hardcoded for Gaming.
  enabledSections = [
    "games"
  ]
  ++ lib.optional cfg.sections.music "music"
  ++ lib.optional cfg.sections.news "news"
  ++ lib.optional cfg.sections.youtube "youtube"
  ++ lib.optional cfg.sections.social "social"
  ++ lib.optional cfg.sections.pokemon "pokemon"
  ++ lib.optional cfg.sections.mii "mii"
  ++ lib.optional cfg.sections.netplay "netplay"
  ++ lib.optional cfg.sections.captures "captures";

  # Background parts the TUI may run on demand (see data.lua refresh()).
  enabledParts =
    lib.optional cfg.parts.library "library" ++ lib.optional cfg.parts.metadata "metadata";

  tui = pkgs.writeShellScriptBin "bigpicture-tui" ''
    export BIGPICTURE_TUI_SECTIONS="${lib.concatStringsSep "," enabledSections}"
    export BIGPICTURE_TUI_PARTS="${lib.concatStringsSep "," enabledParts}"
    exec ${lua}/bin/lua ${luaDir}/bigpicture-tui.lua "$@"
  '';

  desktopEntry = pkgs.makeDesktopItem {
    name = "bigpicture-tui";
    desktopName = "Big Picture";
    comment = "Console-style game library";
    # Terminal = true (letting the launcher pick "the system terminal") is
    # what this used to do, but under Plasma that resolves to konsole
    # specifically -- not installed here, so launching from the app menu
    # failed outright ("Terminal konsole not found"). Wrap explicitly with
    # the configured terminal instead, same as gaming/bigpicture/kiosk.nix's own
    # systemd service already does.
    exec = runInTerminal "${tui}/bin/bigpicture-tui";
    terminal = false;
    categories = [
      "Game"
      "Utility"
    ];
  };

  # Every child option hangs off the master switch and lands in the one
  # "Big Picture" group, so the category screen stays a single row until the
  # feature is on.
in
{
  options.gaming.bigpicture = {
    enable = mkEnableOption "Big Picture (terminal game launcher)" // {
      default = false;
    };

    # ── Frontend sections ────────────────────────────────────────────────────
    sections = {
      music = mkEnableOption "the Music section" // {
        default = true;
      };
      news = mkEnableOption "the News section" // {
        default = true;
      };
      youtube = mkEnableOption "the YouTube section" // {
        default = true;
      };
      social = mkEnableOption "the Friends section" // {
        default = true;
      };
      pokemon = mkEnableOption "the Pokemon section" // {
        default = true;
      };
      mii = mkEnableOption "the Mii section" // {
        default = true;
      };
      netplay = mkEnableOption "the Netplay section" // {
        default = true;
      };
      captures = mkEnableOption "the Captures section" // {
        default = true;
      };
    };

    # ── Background parts ─────────────────────────────────────────────────────
    # These gate the scrapers/units that keep the caches current. The TUI only
    # runs the ones left on (and only if their binaries are installed); with a
    # part off, its cache is used read-only and never refreshed.
    parts = {
      library = mkEnableOption "the game library scrapers (Steam/ROM/GOG/itch)" // {
        default = true;
      };
      metadata = mkEnableOption "the metadata scrapers (box art, achievements, playtime)" // {
        default = true;
      };
      sfx = mkEnableOption "the interface sound pack" // {
        default = true;
      };
      screensaver = mkEnableOption "the attract/screensaver marking" // {
        default = false;
      };
      autostart = mkEnableOption "starting Big Picture at login" // {
        default = false;
      };

      # Declared here (alongside every other parts.* toggle) but read by
      # gaming/bigpicture/emulator-launch.nix, which packages the loading-screen
      # watcher itself (bigpicture-track, scripts/lua/bigpicture-tui-track.lua)
      # next to the emulator dispatch it watches.
      loadingScreen =
        mkEnableOption "a fullscreen loading-screen watcher between picking a ROM and the emulator's own window appearing"
        // {
          default = true;
        };
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [
      tui
      desktopEntry
    ];
  };
}
