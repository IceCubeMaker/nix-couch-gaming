# gaming/modules/voice/voice-chat.nix
# Voice chat in Matrix rooms from the couch: Element Desktop runs hidden in
# the background, and the Voice Chat panel in Big Picture's Quick Access menu
# (tools/decky/voice-chat) lists the rooms, shows who is in each call and
# joins, mutes and leaves -- voice only, never the camera.
#
# The panel drives Element through `couch-voice` (scripts/voice/couch-voice.py),
# which talks to Element's page over Chromium's debugging port on
# 127.0.0.1. Like Steam's own port (see bigpicture/decky.nix), any program
# on this machine could use it, here with the Matrix account logged in.
#
# Log in once: "Show Element" in the panel brings the window up (a keyboard
# helps), then "Hide Element".
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkEnableOption mkOption types;
  cfg = config.gaming.voiceChat;
  port = toString cfg.debugPort;
  # Same session target as console mode (console/console.nix).
  sessionTarget =
    if config.gaming.windowManager == "mango" then
      "mango-session.target"
    else
      "graphical-session.target";

  couch-voice = pkgs.writeShellApplication {
    name = "couch-voice";
    runtimeInputs = [
      (pkgs.python3.withPackages (p: [ p.websockets ]))
      pkgs.xdotool
    ];
    text = ''
      export COUCH_VOICE_PORT=${port}
      export COUCH_VOICE_ELEMENT=${cfg.package}/bin/element-desktop
      export COUCH_VOICE_HIDE_ROOMS=${lib.escapeShellArg (builtins.toJSON cfg.hiddenRooms)}
      export COUCH_VOICE_ONLY_ROOMS=${lib.escapeShellArg (builtins.toJSON cfg.rooms)}
      exec python3 -I ${../../scripts/voice/couch-voice.py} "$@"
    '';
  };
in
{
  options.gaming.voiceChat = {
    enable = mkEnableOption "voice chat in Matrix rooms from Big Picture (Element in the background, a Quick Access panel)";

    package = mkOption {
      type = types.package;
      default = pkgs.callPackage ../../packages/element-desktop/package.nix { };
      defaultText = lib.literalMD "Element Desktop pinned in packages/element-desktop";
      description = ''
        The Element Desktop to run. Calls work best when its built-in Element
        Call is as new as the one the other people in the call use.
      '';
    };

    hiddenRooms = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "Server alerts"
        "!abcdefghijklmnop:example.org"
      ];
      description = ''
        Rooms the Voice Chat panel leaves out, by name or room id: rooms
        nobody calls in, such as bot or alert rooms.
      '';
    };

    rooms = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "Game night" ];
      description = ''
        If set, the only rooms the Voice Chat panel lists, by name or room
        id. Empty: every joined room (minus hiddenRooms).
      '';
    };

    debugPort = mkOption {
      type = types.port;
      default = 9231;
      description = "Local port couch-voice uses to talk to the background Element.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      couch-voice
      cfg.package
    ];

    systemd.user.services.couch-voice-element = {
      description = "Element in the background, for voice chat from Big Picture";
      wantedBy = [ sessionTarget ];
      partOf = [ sessionTarget ];
      after = [ sessionTarget ];
      serviceConfig = {
        # Chromium slows hidden windows down; a call must keep running.
        ExecStart = lib.concatStringsSep " " [
          "${cfg.package}/bin/element-desktop"
          "--hidden"
          "--remote-debugging-port=${port}"
          "--disable-background-timer-throttling"
          "--disable-renderer-backgrounding"
          "--disable-backgrounding-occluded-windows"
        ];
        ExecStartPost = "-${couch-voice}/bin/couch-voice hide --wait";
        Restart = "on-failure";
        RestartSec = 5;
      };
    };
  };
}
