# gaming/modules/streaming/steam-remote-audio.nix
#
# Steam Remote Play streams the monitor of its own null sink
# ("SteamProcessRecording"), not whatever sink the desktop is using. A game
# that is already running when a guest joins stays on its old sink, so the
# guest gets silence while the host still hears the game (Steam loopbacks the
# virtual sink to the real one).
#
# Watch for that sink and move running game streams into it, so a guest joining
# mid-game hears the game without restarting it. Only game/emulator clients are
# moved (see `games`), not voice chat or system sounds. When the sink goes away
# PipeWire moves the streams back to the default sink on its own.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  pactl = "${pkgs.pulseaudio}/bin/pactl";
  jq = "${pkgs.jq}/bin/jq";
  # Lower case; matched against the client's application.name. Covers the
  # emulators and the Wine/Proton launchers (native Steam games included).
  games = "ryujinx|ryubing|retroarch|fritchii|eglantine|lichii|pokedinner|heroic|wine|proton|rocketleague|\\.exe|dolphin|cemu|azahar|rpcs3|ppsspp|melonds|widemelon|duckstation|shadps4|xemu|pcsx2|yuzu|sudachi|citra|vita3k";

  watcher = pkgs.writeShellScriptBin "steam-remote-audio" ''
    set -u
    export LC_ALL=C

    steam_sink() {
      ${pactl} -f json list sinks 2>/dev/null |
        ${jq} -r '.[] | select(.name == "SteamProcessRecording") | .index' |
        head -n1
    }

    move_games() {
      sink="$(steam_sink)" || return 0
      [ -n "$sink" ] || return 0
      ${pactl} -f json list sink-inputs 2>/dev/null |
        ${jq} -r --argjson sink "$sink" --arg re "${games}" '
          .[]
          | select(.sink != $sink)
          | select(((.properties["application.name"] // "") | ascii_downcase) | test($re))
          | .index' |
        while IFS= read -r id; do
          [ -n "$id" ] || continue
          ${pactl} move-sink-input "$id" "$sink" >/dev/null 2>&1 || true
        done
    }

    # Also covers a game stream that existed before this service started.
    move_games

    # Steam creates the sink when a guest joins and the game stream may appear
    # slightly later; both events rerun the (idempotent) move.
    ${pactl} subscribe | while IFS= read -r line; do
      case "$line" in
        *"Event 'new' on sink "#* | *"Event 'new' on sink-input "#* | *"Event 'change' on sink-input "#*)
          move_games
          ;;
      esac
    done
  '';
in
{
  config = lib.mkIf (config.gaming.steam or false) {
    systemd.user.services.steam-remote-audio = {
      description = "Move running game audio into Steam Remote Play's virtual sink";
      wantedBy = [ "default.target" ];
      serviceConfig = {
        ExecStart = "${watcher}/bin/steam-remote-audio";
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}
