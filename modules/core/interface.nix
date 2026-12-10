# gaming/modules/core/interface.nix
# What the gaming setup needs to know about the machine it runs on. Everything
# else in this folder works from these options alone, so the folder can be
# imported into any NixOS config (see README.md). A host that already has its
# own options for these (e.g. a host config with options of its own) maps them here.
{ config, lib, ... }:

let
  inherit (lib) mkOption types;
in
{
  options.gaming = {
    user = mkOption {
      type = types.str;
      example = "alex";
      description = ''
        The account that plays. Steam, the emulators and their configs, saves
        and controller settings are set up in this user's home.
      '';
    };

    windowManager = mkOption {
      type = types.str;
      default = "none";
      example = "openbox";
      description = ''
        The window manager the session runs, if one: "openbox" and other X11
        window managers, or "mango" (Wayland). "none" for a desktop environment
        (KDE, GNOME, ...) or anything else. Console mode and the Big Picture
        kiosk adapt to it; nothing is installed because of it.
      '';
    };

    terminal = mkOption {
      type = types.enum [
        "kitty"
        "alacritty"
        "foot"
        "wezterm"
        "ghostty"
      ];
      default = "kitty";
      description = "Terminal the terminal-based game launchers open in.";
    };

    palette = mkOption {
      type = types.attrsOf types.str;
      # Catppuccin Mocha; role -> hex without '#'.
      default = {
        crust = "11111b";
        mantle = "181825";
        text = "cdd6f4";
        accent = "cba6f7";
        brand = "89b4fa";
      };
      description = "Colours for generated art (the Emulator Settings tile): role -> hex without '#'.";
    };

    secrets = {
      steamgriddbApiKey = mkOption {
        type = types.str;
        default = "";
        description = ''
          SteamGridDB API key (steamgriddb.com, Preferences > API). Fetches box,
          hero and logo art for the ROM shortcuts in Steam. Empty: no art.
          Ends up in the Nix store.
        '';
      };
      retroachievementsUsername = mkOption {
        type = types.str;
        default = "";
        description = "RetroAchievements.org username; empty: emulators are not logged in.";
      };
      retroachievementsPassword = mkOption {
        type = types.str;
        default = "";
        description = "RetroAchievements.org password, used once per rebuild to fetch login tokens. Ends up in the Nix store.";
      };
    };
  };

  # The player's settings are written through home-manager; a host that has no
  # home-manager user for them yet gets one at the system's state version.
  config.home-manager.users.${config.gaming.user}.home.stateVersion =
    lib.mkDefault config.system.stateVersion;
}
