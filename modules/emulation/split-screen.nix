# modules/emulation/split-screen.nix
# `split-screen <nds|3ds> <rom> [players]`: DS/3DS local multiplayer on one
# screen, one tiled emulator per player and Steam pad, for Remote Play Together.
# Patched melonDS (--instances N) and Azahar (--multiplayer), used only by the
# launcher, so the normal emulators stay as they are. See scripts/split-screen/split-screen.py.
# Options: gaming.emulation.splitScreen.*  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.gaming.emulation.splitScreen;

  melonds = pkgs.melonds.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ../../packages/melonds/instances-cli.patch
      ../../packages/melonds/live-instances.patch # SIGUSR1/SIGUSR2: players join and leave live
      ../../packages/melonds/no-menubar.patch # MELONDS_NO_MENUBAR: bare tiles
      ../../packages/melonds/load-state.patch # MELONDS_LOAD_STATE: player 1 goes on from the solo session
    ];
  });
  widemelon = pkgs.callPackage ../../packages/widemelon { };
  azahar = pkgs.azahar.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ../../packages/azahar/multiplayer-cli.patch
      ../../packages/azahar/separate-windows-min-size.patch # small bottom-screen tiles
    ];
  });

  # One fullscreen window showing every player's screens, so Steam's overlay
  # and Remote Play see a single game window (tools/split-screen/combine.c).
  combine =
    pkgs.runCommandCC "split-screen-combine"
      {
        buildInputs = [
          pkgs.libGL
          pkgs.libx11
          pkgs.libxcomposite
        ];
      }
      ''
        mkdir -p $out/bin
        $CC -O2 -Wall -o $out/bin/split-screen-combine ${../../tools/split-screen/combine.c} -lGL -lX11 -lXcomposite
      '';

  python = pkgs.python3.withPackages (ps: [
    ps.evdev
    ps.wordninja
  ]);
  # Steam's own Remote Play guests (invited through the overlay): their Steam
  # persona names for the player labels, see scripts/split-screen/split-screen.py guest_names.
  steamRemotePlayGuests = pkgs.writeShellScriptBin "steam-remote-play-guests" ''
    exec ${python}/bin/python3 ${../../scripts/streaming/steam-remote-play-guests.py} "$@"
  '';
  launcher = pkgs.writeShellScriptBin "split-screen" ''
    export SPLIT_MELONDS=${melonds}/bin/melonDS
    ${lib.optionalString cfg.enhancedSolo "export SPLIT_SOLO=${widemelon}/bin/widemelon"}
    export SPLIT_AZAHAR=${azahar}/bin/azahar
    export SPLIT_AZAHAR_ROOM=${azahar}/bin/azahar-room
    export SPLIT_XDOTOOL=${pkgs.xdotool}/bin/xdotool
    export SPLIT_XPROP=${pkgs.xprop}/bin/xprop
    export SPLIT_SH=${pkgs.bash}/bin/sh
    export SPLIT_GL_LIB=${pkgs.libglvnd}/lib   # for Steam's overlay, kept in the emulators
    export SPLIT_PREP=${../../scripts/controllers/bigpicture-controller-prep.py}
    export SPLIT_SCREENS=${../../scripts/split-screen/ds-screens.py}
    export DS_GAMES=${../../assets/ds-games.tsv}
    # The name chips and the on-screen keyboard are guikit windows this flake
    # does not install (tools/split-screen/*-gui.py): use them when the system
    # has them; without, split-screen runs with no labels (split-screen.py logs
    # "no labels") and no keyboard.
    if [ -x /run/current-system/sw/bin/split-screen-labels ]; then
      export SPLIT_LABELS=/run/current-system/sw/bin/split-screen-labels
    fi
    if [ -x /run/current-system/sw/bin/split-screen-keyboard ]; then
      export SPLIT_KEYBOARD=/run/current-system/sw/bin/split-screen-keyboard
    else
      echo "split-screen: split-screen-keyboard is not installed, players cannot type in games" >&2
    fi
    export SPLIT_RP_GUESTS=${steamRemotePlayGuests}/bin/steam-remote-play-guests
    export SPLIT_COMBINE=${combine}/bin/split-screen-combine
    exec ${python}/bin/python3 ${../../scripts/split-screen/split-screen.py} "$@"
  '';
  # ds-screens prep <nds|n3ds> ROM: the single-player layout for the game's
  # role (assets/ds-games.tsv), run by the DS/3DS tiles before the emulator.
  dsScreens = pkgs.writeShellScriptBin "ds-screens" ''
    unset LD_PRELOAD   # Steam's overlay (the tiles run under it) needs a libGL python lacks
    export SPLIT_XDOTOOL=${pkgs.xdotool}/bin/xdotool
    export DS_GAMES=${../../assets/ds-games.tsv}
    exec ${pkgs.python3}/bin/python3 ${../../scripts/split-screen/ds-screens.py} "$@"
  '';
in
{
  options.gaming.emulation.splitScreen = {
    enable = lib.mkEnableOption "split-screen DS/3DS local multiplayer (one tiled emulator per Steam pad)";
    enhancedSolo = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Start DS games played alone in WideMelon with the enhanced look (widescreen, rounded models, cel shading, sun shadows, smooth textures). When a guest joins, plain melonDS split screen goes on from the same moment. Needs a fast GPU. Off: DS games played alone use the platform's chosen emulator.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      launcher
      dsScreens
    ];
  };
}
