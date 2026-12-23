# gaming/modules/bigpicture/decky.nix
# Decky Loader: plugins inside Steam's Big Picture, in the Quick Access menu
# (the "..." button). Comes with the SteamGridDB plugin, which picks covers,
# heroes, logos and icons for any tile right in Big Picture (it asks for your
# SteamGridDB API key the first time). With emulator menu settings it also
# gets Couch Settings (tools/decky/couch-settings), with gaming.voiceChat the
# Voice Chat panel (tools/decky/voice-chat), with hardware.bluetooth a
# Bluetooth panel (tools/decky/bluetooth, named "Couch Bluetooth" so Decky
# never offers the store's own "Bluetooth" plugin as its update), and always
# Time Left (tools/decky/time-left: the home page's Recent Games row lists
# started games by estimated time left to finish). More plugins install from
# Decky's own store in the same menu.
#
# Decky talks to Steam's UI through Chromium's remote debugging port
# (localhost:8080), which Steam opens when ~/.steam/steam/.cef-enable-remote-debugging
# exists; any program on this machine can then script Steam's UI.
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
  cfg = config.gaming.decky;
  user = config.gaming.user;
  home = config.users.users.${user}.home;
  group = config.users.users.${user}.group;
  stateDir = "${home}/homebrew"; # where Decky lives on SteamOS too
  # The stand-in game ROM tiles run as (streaming/play-together.nix); Couch
  # Settings brings Big Picture back to the tile's page when it ends.
  donor =
    if (config.gaming.playTogether.enable or false) then config.gaming.playTogether.donorAppId else null;

  decky = pkgs.callPackage ../../packages/decky-loader/package.nix { };
  couchSettings = pkgs.callPackage ../../tools/decky/couch-settings/package.nix {
    positionalApps = cfg.positionalButtonApps;
    playTogetherDonor = donor;
    inherit (cfg.couchSettings) platformCollections;
  };
  voiceChat = pkgs.callPackage ../../tools/decky/voice-chat/package.nix { };
  bluetooth = pkgs.callPackage ../../tools/decky/bluetooth/package.nix { };
  timeLeft = pkgs.callPackage ../../tools/decky/time-left/package.nix {
    inherit (cfg.timeLeft) defaultMenuAccounts;
  };

  # A plugin as Decky's store serves it: the store names each zip by its sha256.
  storePlugin =
    {
      name,
      version,
      sha256,
    }:
    pkgs.fetchurl {
      name = "decky-${lib.toLower name}-${version}.zip";
      url = "https://cdn.tzatzikiweeb.moe/file/steam-deck-homebrew/versions/${sha256}.zip";
      inherit sha256;
    };
in
{
  options.gaming.decky = {
    enable = mkEnableOption "Decky Loader (plugins in Big Picture's Quick Access menu)";

    plugins = mkOption {
      type = types.listOf types.package;
      default = [
        (storePlugin {
          name = "SteamGridDB";
          # 1.8.1 fails to load with Decky 4 on Steam's Dec 2026 UI.
          version = "1.9.0";
          sha256 = "47f97308170fd28a0709875823b5c6ceade1ee6bbc4afb7b5d8cd2e9ed0c3dc1";
        })
      ];
      defaultText = lib.literalMD "the SteamGridDB plugin";
      description = ''
        Plugin zips (Decky store format) installed at start when that plugin
        is missing or older. A newer version installed from Decky's store in
        Big Picture is left alone.
      '';
    };

    timeLeft.defaultMenuAccounts = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "couchplayer" ];
      description = ''
        Steam login names (not display names) that keep Steam's own home page
        instead of the Time Left menu. Everything else of Time Left stays off
        for them too.
      '';
    };

    positionalButtonApps = mkOption {
      type = types.listOf types.int;
      default = [ ];
      example = [ 2679460 ];
      description = ''
        Steam appids of games whose on-screen button layout follows Xbox
        positions (A at the bottom, B on the right). While one runs, Couch
        Settings turns off Steam's "Use Nintendo Button Layout" on Nintendo
        controllers, so the right button does what the game shows on the
        right; it turns back on when the game closes.
      '';
    };

    couchSettings.platformCollections = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Couch Settings keeps one Steam collection per system ("SNES",
        "Game Boy Advance", "Apps", ...) holding exactly the shortcuts the
        shortcut sync labelled with it, so the library can be browsed by
        system instead of one long Non-Steam list. Updated when the plugin
        loads and when shortcuts.vdf changes. Only collections the plugin
        made itself are changed; your own collections are left alone, also
        one with the same name as a system.
      '';
    };

    builtPlugins = mkOption {
      type = types.listOf types.package;
      default =
        lib.optional (
          config.gaming.emulation.menus != { }
          || cfg.positionalButtonApps != [ ]
          || donor != null
          || cfg.couchSettings.platformCollections
        ) couchSettings
        ++ lib.optional config.gaming.voiceChat.enable voiceChat
        # The panel drives bluetoothctl, which only exists with NixOS's Bluetooth.
        ++ lib.optional config.hardware.bluetooth.enable bluetooth
        ++ [ timeLeft ];
      defaultText = lib.literalMD "Couch Settings (when an emulator has menu settings, positionalButtonApps is set, Play Together has a donor game or couchSettings.platformCollections is on), Voice Chat (with gaming.voiceChat), Bluetooth (with hardware.bluetooth.enable), and Time Left";
      description = ''
        Plugins built by Nix: packages whose top-level folders are Decky
        plugin folders. Copied in fresh at every start, so they always match
        this config.
      '';
    };
  };

  config = mkIf cfg.enable {
    # Decky must start as root (it drops to the player for plugins).
    systemd.services.decky-loader = {
      description = "Decky Loader (Steam Big Picture plugins)";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      environment = {
        UNPRIVILEGED_USER = user;
        UNPRIVILEGED_PATH = stateDir;
        PLUGIN_PATH = "${stateDir}/plugins";
      };
      path = [
        pkgs.unzip
        pkgs.coreutils
        pkgs.jq
      ];
      preStart = ''
        mkdir -p ${stateDir}/plugins
        for zip in ${lib.escapeShellArgs cfg.plugins}; do
          top=$(unzip -Z1 "$zip" | head -1 | cut -d/ -f1)
          # Missing or older than this zip: (re)install. A newer version from
          # Decky's store stays.
          have=$(jq -r '.version // ""' "${stateDir}/plugins/$top/package.json" 2>/dev/null || true)
          want=$(unzip -p "$zip" "$top/package.json" | jq -r '.version // ""')
          if [ -z "$have" ] || [ "$(printf '%s\n%s\n' "$have" "$want" | sort -V | tail -1)" != "$have" ]; then
            rm -rf "${stateDir}/plugins/$top"
            unzip -q "$zip" -d ${stateDir}/plugins
          fi
        done
        settings=${stateDir}/settings/loader.json
        mkdir -p "$(dirname "$settings")"
        [ -s "$settings" ] || echo '{}' > "$settings"
        # Drop plugins this flake built earlier but no longer builds (renamed
        # or switched off), recognised by the repository in their package.json,
        # together with their entry in Decky's menu order.
        built=$(for pkg in ${lib.escapeShellArgs cfg.builtPlugins}; do
          for dir in "$pkg"/*/; do basename "$dir"; done
        done)
        for dir in ${stateDir}/plugins/*/; do
          printf '%s\n' "$built" | grep -Fxq "$(basename "$dir")" && continue
          jq -r '.repository.url // ""' "$dir/package.json" 2>/dev/null \
            | grep -q 'IceCubeMaker/nix-couch-gaming' || continue
          old=$(jq -r '.name // ""' "$dir/plugin.json" 2>/dev/null || true)
          rm -rf "$dir"
          jq --arg n "$old" '.pluginOrder = ((.pluginOrder // []) | map(select(. != $n)))' \
            "$settings" > "$settings.tmp" && mv "$settings.tmp" "$settings"
        done
        for pkg in ${lib.escapeShellArgs cfg.builtPlugins}; do
          for dir in "$pkg"/*/; do
            name=$(basename "$dir")
            rm -rf "${stateDir}/plugins/$name"
            cp -r --no-preserve=mode "$dir" "${stateDir}/plugins/$name"
            # Decky's menu lists only the plugins in its saved order, and only
            # its own store adds to it; put a built plugin at the end.
            jq --arg n "$(jq -r .name "$dir/plugin.json")" \
              '.pluginOrder = ((.pluginOrder // []) | if any(.[]; . == $n) then . else . + [$n] end)' \
              "$settings" > "$settings.tmp" && mv "$settings.tmp" "$settings"
          done
        done
        chown -R ${user}: ${stateDir}
      '';
      serviceConfig = {
        ExecStart = "${decky}/bin/decky-loader";
        KillMode = "process";
        TimeoutStopSec = 45;
        # Without it a crashed Decky stays down (and every panel gone) until reboot.
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    # tmpfiles creates missing parents as root, so the player's own
    # ~/.local and ~/.local/share are listed first (mode "-": an existing
    # directory keeps its mode, a new one gets 0755).
    systemd.tmpfiles.rules = [
      "d ${home}/.local - ${user} ${group} -"
      "d ${home}/.local/share - ${user} ${group} -"
      "d ${home}/.local/share/Steam 0755 ${user} ${group} -"
      "f ${home}/.local/share/Steam/.cef-enable-remote-debugging 0644 ${user} ${group} -"
    ];
  };
}
