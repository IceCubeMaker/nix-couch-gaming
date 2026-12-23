# gaming/examples/living-room.nix
# A living-room console like franz's ChillPuter: openbox session that logs in
# and opens Steam Big Picture, every emulator as Steam tiles, controller
# navigation, Remote Play "play together". Copy it into your own config and
# change the marked values.
{ ... }:

{
  # Where the Emulator Settings app saves (created on first save). From another
  # setup use lib.nix: (inputs.gaming.lib.settingsFile ./game-settings.json)
  # with flakes, or ((import (gaming + "/lib.nix")).settingsFile ./game-settings.json)
  # without (the outer parentheses matter inside an imports list).
  imports = [ (import ../modules/games/game-settings-overrides.nix ./game-settings.json) ];

  # ── yours ───────────────────────────────────────────────────────────────
  users.users.alex = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "input"
    ];
  };
  gaming.user = "alex"; # the account that plays
  gaming.gamesDir = "~/Games"; # ROMs go in ~/Games/ROMs/<platform>

  # A console-style session: autologin into openbox, Big Picture on top.
  # Leave these out to keep your own desktop; Steam & co. still install.
  services.xserver.enable = true;
  services.xserver.windowManager.openbox.enable = true;
  services.displayManager.autoLogin = {
    enable = true;
    user = "alex";
  };
  gaming.windowManager = "openbox";

  # ── gaming ─────────────────────────────────────────────────────────────
  gaming = {
    steam = true;
    heroic = true;
    # The "Emulator Settings" tile in Big Picture needs its window program
    # (tools/game-settings, built on guikit), which this flake does not
    # package. Once you have installed it:
    #   settingsApp = { enable = true; guiCommand = "/run/current-system/sw/bin/game-settings-gui"; };
    controllers = {
      enable = true;
      chords = {
        enable = true;
        gameChords = true;
        guideOverlay = false;
      };
    };
    playTogether.enable = true;
  };
  gaming.console.enable = true; # Big Picture at login, power button sleeps
  gaming.decky.enable = true; # plugins in Big Picture: SteamGridDB art picker, Decky's store
  gaming.bigpicture.steamShortcuts.enable = true; # every ROM becomes a Steam tile
  gaming.emulation = {
    bundle = "all";
    platforms = {
      nes.enable = true;
      snes.enable = true;
      n64.enable = true;
      gc.enable = true;
      wii.enable = true;
      wiiu.enable = true;
      switch.enable = true;
      gb.enable = true;
      gbc.enable = true;
      gba.enable = true;
      nds.enable = true;
      n3ds.enable = true;
    };
    mods.enable = true;
    splitScreen.enable = true;
  };
}
