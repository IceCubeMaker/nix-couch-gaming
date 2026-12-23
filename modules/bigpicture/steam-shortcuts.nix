# modules/bigpicture/steam-shortcuts.nix
#
# Auto-generates a Steam "non-Steam game" shortcut — with SteamGridDB box
# art — for every ROM in an enabled emulation platform's folder, so they show
# up as ordinary tiles in Steam's own library / Big Picture, the ROM
# equivalent of SteamOS Game Mode scanning installed games. Console mode
# (modules/console/console.nix) runs it right before Steam starts and after
# Steam quits; the periodic timer below is the fallback for any other session.
#
# Writes shortcuts.vdf directly (lua/bigpicture/steam/bigpicture-steam-shortcuts.lua,
# Valve's binary KeyValues format) rather than depending on Steam ROM
# Manager: SRM is Electron-based and GUI-first, and its on-disk config
# schema isn't documented anywhere reachable, where shortcuts.vdf's format is
# stable and well understood. Every generated shortcut's Exe is
# bigpicture-retroarch (gaming/bigpicture/emulator-launch.nix) — the exact
# dispatcher the TUI already uses — so a ROM launched from Steam resolves to
# the same emulator choice as everywhere else in this flake.
#
# Never touches shortcuts.vdf while Steam is running (checked in the script
# itself, every run): Steam keeps its own in-memory copy and overwrites the
# file with it on exit, so an edit made while Steam is up is silently
# discarded. This module only ever *reads* Steam's on-disk state and writes
# to it between sessions — it does not start, stop, or otherwise touch a
# running Steam process.
#
# Options: gaming.bigpicture.steamShortcuts.*  — gaming / Big Picture.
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
  cfg = config.gaming.bigpicture.steamShortcuts;
  ecfg = config.gaming.emulation;
  secrets = config.gaming.secrets;
  user = config.gaming.user;

  platformData = import ../emulation/platforms.nix { inherit lib pkgs; };
  inherit (platformData) platforms;

  gamesDirAbs =
    let
      gd = config.gaming.gamesDir;
    in
    if lib.hasPrefix "~/" gd then "/home/${user}" + lib.removePrefix "~" gd else gd;
  romRoot = "${gamesDirAbs}/ROMs";

  enabledPlatforms = lib.filterAttrs (
    key: _: ecfg.platforms ? ${key} && ecfg.platforms.${key}.enable
  ) platforms;
  platformSpec = lib.concatStringsSep "," (
    lib.mapAttrsToList (key: plat: "${key}:${plat.dir}:${plat.label}") enabledPlatforms
  );
  # Each platform's own ROM extensions (platforms.nix), so the folder scan
  # also finds formats only that platform uses (.wux, .cia, ...) in subfolders.
  romExtSpec = lib.concatStringsSep " " (
    lib.mapAttrsToList (
      key: plat: "${key}:${lib.concatStringsSep "," (plat.extensions or [ ])}"
    ) (lib.filterAttrs (_: plat: (plat.extensions or [ ]) != [ ]) enabledPlatforms)
  );

  luaDir = ../../lua;
  lua = pkgs.lua5_3;

  # Same "current system" symlink the console-mode services rely on
  # (PATH=/run/current-system/sw/bin:...) — stable across rebuilds,
  # unlike the store path, and the only way to reference bigpicture-retroarch
  # without duplicating gaming/bigpicture/emulator-launch.nix's dispatch table here.
  retroarchBin = "/run/current-system/sw/bin/bigpicture-retroarch";

  syncScript = pkgs.writeShellScriptBin "bigpicture-steam-shortcuts" ''
    export ROM_ROOT=${lib.escapeShellArg romRoot}
    export BIGPICTURE_PLATFORMS=${lib.escapeShellArg platformSpec}
    export BIGPICTURE_ROM_EXT=${lib.escapeShellArg romExtSpec}
    export BIGPICTURE_RETROARCH=${lib.escapeShellArg retroarchBin}
    export BIGPICTURE_CURL=${pkgs.curl}/bin/curl
    export STEAMGRIDDB_API_KEY=${lib.escapeShellArg secrets.steamgriddbApiKey}
    export BIGPICTURE_APPS=${lib.escapeShellArg appSpec}
    export BIGPICTURE_ROM_OVERRIDES=${lib.escapeShellArg romOverrideSpec}
    # hand-picked tile art (library.tsv), applied over everything else
    # cmp/install for the art library copies, pgrep for the "is Steam
    # running" check and magick for app tiles' wide capsule: console mode
    # runs this from steam-bigpicture-autostart, whose PATH is NixOS's unit
    # default (coreutils, findutils, grep, sed, systemd). Without pgrep the
    # check always said "not running".
    export PATH=${
      lib.makeBinPath [
        pkgs.diffutils
        pkgs.coreutils
        pkgs.findutils
        pkgs.procps
        pkgs.imagemagick
      ]
    }:$PATH
    ${lib.optionalString (cfg.artLibrary != null) "export BIGPICTURE_ART_LIBRARY=${cfg.artLibrary}"}
    export BIGPICTURE_HIDE_EXT=${
      lib.escapeShellArg (
        lib.concatStringsSep " " (
          lib.mapAttrsToList (key: exts: "${key}:${lib.concatStringsSep "," exts}") cfg.hideExtensions
        )
      )
    }
    export BIGPICTURE_HIDE_FILES=${
      lib.escapeShellArg (
        lib.concatStringsSep "\n" (
          lib.concatLists (
            lib.mapAttrsToList (key: files: map (f: "${key}\t${f}") files) cfg.hideFiles
          )
        )
      )
    }
    # One sync at a time: console mode's pre-start and stop-post passes and
    # the timer all run this, and two overlapping runs wrote the same
    # shortcuts.vdf. The pre-start pass waits briefly (Steam is waiting on
    # it), the others up to 15 min for a full sync with art downloads.
    lock="''${XDG_RUNTIME_DIR:-/tmp}/bigpicture-steam-shortcuts-$(id -u).lock"
    wait=900
    [ "''${1-}" = "--if-changed" ] && wait=30
    ${pkgs.util-linux}/bin/flock -w "$wait" -E 75 "$lock" \
      ${lua}/bin/lua ${luaDir}/bigpicture/steam/bigpicture-steam-shortcuts.lua "$@"
    rc=$?
    if [ "$rc" = 75 ]; then
      echo "bigpicture-steam-shortcuts: another sync is still running after ''${wait}s — skipping" >&2
      exit 0
    fi
    exit "$rc"
  '';

  # title<TAB>exe<TAB>args<TAB>label<TAB>art, one per line (see the .lua's header).
  appSpec = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (title: a: "${title}\t${a.exe}\t${a.args}\t${a.label}\t${a.art}") cfg.apps
  );

  # platform<TAB>rom file<TAB>exe<TAB>args<TAB>label, one per line: a ROM whose
  # tile would otherwise launch the platform emulator instead runs this exe
  # (e.g. a native recomp/port of that one game).
  romOverrideSpec = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      platform: roms:
      lib.concatStringsSep "\n" (
        lib.mapAttrsToList (file: o: "${platform}\t${file}\t${o.exe}\t${o.args}\t${o.label}") roms
      )
    ) cfg.romOverrides
  );

in
{
  options.gaming.bigpicture.steamShortcuts = {
    enable =
      mkEnableOption "a Steam library entry (with SteamGridDB art) for every ROM, so they appear as tiles in Steam Big Picture"
      // {
        default = false;
        description = ''
          Writes shortcuts.vdf directly, so every ROM in an enabled emulation
          platform's folder shows up as an ordinary Steam library tile,
          launched through the same bigpicture-retroarch dispatch the TUI
          uses. Box art comes from SteamGridDB when
          custom.secrets.steamgriddbApiKey is set; left empty, shortcuts are
          still created, just without art.

          Only ever touches shortcuts.vdf while Steam is not running — it
          skips the run entirely otherwise, since Steam overwrites the file
          from its own in-memory copy the moment it next exits.
        '';
      };

    syncInterval = mkOption {
      type = types.str;
      default = "60min";
      example = "15min";
      description = "How often the background timer refreshes the ROM shortcuts (systemd time span). The sync also runs right before Steam starts.";
    };

    artFitInterval = mkOption {
      type = types.str;
      default = "1d";
      example = "6h";
      description = "How often the background timer makes Steam-sized copies of new local artwork (systemd time span).";
    };

    artLibrary = mkOption {
      type = types.nullOr types.path;
      default = null;
      example = lib.literalExpression "./game-art";
      description = ''
        A folder of hand-picked tile art: library.tsv with rows
        "platform<TAB>tile title<TAB>slot<TAB>file" (slots: portrait, wide,
        hero, logo) next to the images. It wins over downloaded art.
      '';
    };

    hideExtensions = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = { };
      example = {
        n3ds = [ "cia" ];
      };
      description = "Per platform key, file types (without the dot) that get no Steam tile, e.g. games the emulator can't run.";
    };

    hideFiles = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = { };
      example = {
        switch = [ "Some Game - test build [0100000000000000][v0].nsp" ];
      };
      description = "Per platform key, ROM files (base name, as in the platform folder) that get no Steam tile, e.g. a duplicate or test build of a game that has a better tile. The file itself is left alone.";
    };

    # Non-ROM tiles (e.g. Heroic games), keyed by the title Steam shows.
    apps = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            exe = mkOption {
              type = types.str;
              description = "Absolute path Steam runs.";
            };
            args = mkOption {
              type = types.str;
              default = "";
              description = "Steam launch options.";
            };
            label = mkOption {
              type = types.str;
              default = "Apps";
              description = "Steam collection tag.";
            };
            art = mkOption {
              type = types.str;
              default = "";
              description = "A folder with the tile's own art (portrait.png, wide.png, hero.png, logo.png, icon.png; any may be missing). Replaces whatever art the tile had.";
            };
          };
        }
      );
      default = { };
      description = "Extra non-Steam shortcuts written alongside the ROM ones.";
    };

    # Per-ROM launch overrides, e.g. a native recomp of one N64 game instead
    # of the platform's emulator. Keyed by platform key, then ROM file name
    # (the file's base name as it sits in the platform folder).
    romOverrides = mkOption {
      type = types.attrsOf (
        types.attrsOf (
          types.submodule {
            options = {
              exe = mkOption {
                type = types.str;
                description = "Absolute path Steam runs instead of the emulator dispatcher.";
              };
              args = mkOption {
                type = types.str;
                default = "";
                description = "Steam launch options.";
              };
              label = mkOption {
                type = types.str;
                default = "";
                description = "Steam collection tag; empty keeps the platform label.";
              };
            };
          }
        )
      );
      default = { };
      example = lib.literalExpression ''
        {
          n64."Majora's Mask (U) [!].v64" = {
            exe = "/run/current-system/sw/bin/zelda64recompiled";
          };
        }
      '';
      description = ''
        Per-ROM launch overrides: a ROM whose Steam tile would otherwise
        launch its platform emulator instead runs `exe` (with `args`). Use
        this for a native recomp/port of a single game, keeping the same tile
        (no duplicate emulator entry). Keyed by platform key, then the ROM
        file's base name.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.gaming.steam;
        message = "gaming.bigpicture.steamShortcuts needs gaming.steam enabled (there is no Steam to make shortcuts for otherwise).";
      }
    ];

    environment.systemPackages = [ syncScript ];

    systemd.user.services.bigpicture-steam-shortcuts = {
      description = "Sync Steam library shortcuts for ROMs (skips while Steam is running)";
      serviceConfig = {
        Type = "oneshot";
        Environment = [ "PATH=/run/current-system/sw/bin:/usr/bin:/bin" ];
        ExecStart = "${syncScript}/bin/bigpicture-steam-shortcuts";
      };
    };

    # Catches ROMs added while a previous session's Steam was running (the
    # sync around Steam's start in console mode is the primary path; this is
    # only the fallback for whatever that missed).
    systemd.user.timers.bigpicture-steam-shortcuts = {
      description = "Periodically sync Steam ROM shortcuts";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = cfg.syncInterval;
      };
    };
  };
}
