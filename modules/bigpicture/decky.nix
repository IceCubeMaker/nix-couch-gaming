# gaming/modules/bigpicture/decky.nix
# Decky Loader: plugins inside Steam's Big Picture, in the Quick Access menu
# (the "..." button). Comes with the SteamGridDB plugin, which picks covers,
# heroes, logos and icons for any tile right in Big Picture (it asks for your
# SteamGridDB API key the first time). With emulator menu settings it also
# gets Couch Settings (tools/decky/couch-settings), with gaming.voiceChat the
# Voice Chat panel (tools/decky/voice-chat), and always a Bluetooth panel
# (tools/decky/bluetooth) and Time Left (tools/decky/time-left: the home
# page's Recent Games row lists started games by estimated time left to
# finish). More plugins install from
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

  decky = pkgs.callPackage ../../packages/decky-loader/package.nix { };
  couchSettings = pkgs.callPackage ../../tools/decky/couch-settings/package.nix { };
  voiceChat = pkgs.callPackage ../../tools/decky/voice-chat/package.nix { };
  bluetooth = pkgs.callPackage ../../tools/decky/bluetooth/package.nix { };
  timeLeft = pkgs.callPackage ../../tools/decky/time-left/package.nix { };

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
          version = "1.8.1";
          sha256 = "e84f5b1f111af8862b06218479491fbf61036e1bfd9f16f93f9901e9b9ebc5e0";
        })
      ];
      defaultText = lib.literalMD "the SteamGridDB plugin";
      description = ''
        Plugin zips (Decky store format) installed at start when that plugin
        is missing. Plugins installed or updated from Decky's store in Big
        Picture are left alone.
      '';
    };

    builtPlugins = mkOption {
      type = types.listOf types.package;
      default =
        lib.optional (config.gaming.emulation.menus != { }) couchSettings
        ++ lib.optional config.gaming.voiceChat.enable voiceChat
        ++ [
          bluetooth
          timeLeft
        ];
      defaultText = lib.literalMD "Couch Settings (when an emulator has menu settings), Voice Chat (with gaming.voiceChat), Bluetooth, and Time Left";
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
          [ -e "${stateDir}/plugins/$top" ] || unzip -q "$zip" -d ${stateDir}/plugins
        done
        for pkg in ${lib.escapeShellArgs cfg.builtPlugins}; do
          for dir in "$pkg"/*/; do
            name=$(basename "$dir")
            rm -rf "${stateDir}/plugins/$name"
            cp -r --no-preserve=mode "$dir" "${stateDir}/plugins/$name"
            # Decky's menu lists only the plugins in its saved order, and only
            # its own store adds to it; put a built plugin at the end.
            settings=${stateDir}/settings/loader.json
            mkdir -p "$(dirname "$settings")"
            [ -s "$settings" ] || echo '{}' > "$settings"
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
      };
    };

    systemd.tmpfiles.rules = [
      "d ${home}/.local/share/Steam 0755 ${user} ${group} -"
      "f ${home}/.local/share/Steam/.cef-enable-remote-debugging 0644 ${user} ${group} -"
    ];
  };
}
