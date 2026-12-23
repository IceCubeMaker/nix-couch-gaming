# modules/emulation/mods.nix
# Game mods: a manager (CLI + desktop entry) that downloads texture packs
# (RetroArch, Dolphin), Switch patches (Ryujinx), port mods and ROM-hack
# patches on demand, from GitHub and GameBanana, plus the native PC ports
# those mods target. Mods are fetched when you ask for them -- not when the system
# rebuilds -- so they stay current; only the manager and the ports are
# declarative. ROMs are never downloaded: patches are applied to a ROM you own.
# Options: gaming.emulation.mods.*  — gaming.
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
  cfg = config.gaming.emulation.mods;
  user = config.gaming.user;
  home = "/home/${user}";
  expand = p: if lib.hasPrefix "~/" p then home + lib.removePrefix "~" p else p;

  modsDirAbs = expand cfg.modsDir;
  gamesDirAbs = config.gaming.gamesPath;
  romRoot = "${gamesDirAbs}/ROMs";

  # Catalog keys here are rendered as the game picker; keep in step with the
  # games table in lua/emulation/game-mods-catalog.lua.
  gameKeys = [
    "mario64"
    "mariokart64"
    "oot"
    "majora"
    "smw"
    "alttp"
    "earthbound"
    "zelda2"
    "kirbyairride"
    "mariokartwii"
    "twilightprincess"
    "doubledash"
    "ttyd"
    "luigismansion"
    "animalcrossing"
    "pikmin2"
    "pokemonxd"
    "mariowonder"
  ];

  # Native PC ports whose mods the manager installs. Each needs its own ROM
  # added to the Nix store first (nixpkgs' requireFile contract), so this is off
  # by default and enabling it without the ROM stops the build with directions.
  nativePorts = [
    pkgs.sm64ex
    pkgs.sm64coopdx
    pkgs._2ship2harkinian
    pkgs.zelda64recomp
  ];

  # The manager script: pin the folders and the enabled games, put the tools it
  # shells out to on PATH, then run the vendored Lua. The three Lua files are
  # copied side by side so game-mods.lua's dofile() of its siblings resolves.
  gameModsSrc = pkgs.runCommandLocal "game-mods-src" { } ''
    mkdir -p $out
    cp ${../../lua/emulation/game-mods.lua} $out/game-mods.lua
    cp ${../../lua/emulation/game-mods-core.lua} $out/game-mods-core.lua
    cp ${../../lua/emulation/game-mods-catalog.lua} $out/game-mods-catalog.lua
  '';

  manager = pkgs.writeShellScriptBin "game-mods" ''
    export GAME_MODS_HOME=${lib.escapeShellArg home}
    export GAME_MODS_DIR=${lib.escapeShellArg modsDirAbs}
    export GAME_MODS_ROM_ROOT=${lib.escapeShellArg romRoot}
    export GAME_MODS_RETROARCH=${lib.escapeShellArg "${home}/.config/retroarch"}
    export GAME_MODS_DOLPHIN=${lib.escapeShellArg "${home}/.local/share/dolphin-emu"}
    export GAME_MODS_RYUJINX=${lib.escapeShellArg "${home}/.config/Ryujinx"}
    export GAME_MODS_GAMES=${lib.escapeShellArg (lib.concatStringsSep "," cfg.games)}
    export PATH=${
      lib.makeBinPath [
        pkgs.curl
        pkgs.jq
        pkgs.unzip
        pkgs.p7zip
        pkgs.unrar
        pkgs.flips
        pkgs.git
        pkgs.coreutils
        pkgs.findutils
      ]
    }:$PATH
    exec ${pkgs.lua5_3}/bin/lua ${gameModsSrc}/game-mods.lua "$@"
  '';

  desktopEntry = pkgs.makeDesktopItem {
    name = "game-mods";
    desktopName = "Game Mods";
    comment = "Download and install mods for emulated games";
    exec = "${manager}/bin/game-mods";
    terminal = true;
    categories = [
      "Game"
      "Utility"
    ];
  };
in
{
  options.gaming.emulation.mods = {
    enable = mkEnableOption "the game mod manager" // {
      default = false;
      description = "Install a manager for game mods: HD texture packs, native-port mods and ROM-hack patches. Mods download when you choose them, not when the system rebuilds.";
    };

    games = mkOption {
      type = types.listOf (types.enum gameKeys);
      default = gameKeys;
      description = "Which games the mod manager covers. Each gets its own folder under the mods folder. An empty list covers none.";
    };

    modsDir = mkOption {
      type = types.str;
      default = "~/Games/Mods";
      description = "Where downloaded mods, caches and patched ROMs are kept. Leave it with your other game files.";
    };

    nativePorts = mkEnableOption "the native PC game ports" // {
      default = false;
      description = "Also install the native PC ports that support mods: sm64ex, sm64coopdx, 2 Ship 2 Harkinian and Zelda 64 Recomp. Each needs its own ROM added to the Nix store first, or the build stops with instructions for doing that.";
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [
      manager
      desktopEntry
    ]
    ++ lib.optionals cfg.nativePorts nativePorts;

    # Mod staging folders, plus every emulator/port folder the manager installs
    # into, so a download never lands on a missing directory.
    systemd.tmpfiles.rules = [
      "d ${modsDirAbs} 0755 ${user} users -"
    ]
    ++ map (g: "d ${modsDirAbs}/${g} 0755 ${user} users -") cfg.games
    ++ [
      "d ${modsDirAbs}/cache 0755 ${user} users -"
      "d ${home}/.config/retroarch/system/Mupen64Plus/hires_texture 0755 ${user} users -"
      "d ${home}/.config/retroarch/system/Mupen64Plus/cache 0755 ${user} users -"
      "d ${home}/.local/share/sm64coopdx/mods 0755 ${user} users -"
      "d ${home}/.local/share/2ship/mods 0755 ${user} users -"
      "d ${home}/.config/Zelda64Recompiled/mods 0755 ${user} users -"
      "d ${home}/.config/Ryujinx/mods/contents 0755 ${user} users -"
    ];
  };
}
