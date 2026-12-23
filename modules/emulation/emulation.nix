# modules/emulation/emulation.nix
# Game console emulation. Pick a bundle to reveal its platforms; each platform
# is off by default and gets its own ROM folder under the gaming games folder.
# An emulator choice mixes standalone emulators and RetroArch cores: choosing a
# RetroArch core auto-installs the RetroArch frontend.
# Options: gaming.emulation.*  — emulation.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption mkEnableOption types;
  cfg = config.gaming.emulation;
  user = config.gaming.user;

  # Platform/emulator data (the `platforms` attrset, `emu`/`ra` helpers,
  # bundle labels) and the "configured choice -> concrete entry" resolver
  # now live in their own file, shared with
  # modules/bigpicture/emulator-launch.nix — see that file's header for why.
  platformData = import ./platforms.nix { inherit lib pkgs; };
  inherit (platformData) bundleLabels platforms selectedEntryFor;

  gamesDirAbs = config.gaming.gamesPath;
  romRoot = "${gamesDirAbs}/ROMs";

  # Flattens every platform folder under the ROM root: moves any file that
  # sits inside a subfolder up to the platform folder, then removes the now
  # empty subfolders. Name collisions are disambiguated with a _1/_2 suffix.
  flattenRoms = pkgs.writeScriptBin "flatten-roms" (
    builtins.replaceStrings
      [ "@python3@" ]
      [
        "${pkgs.python3}"
      ]
      (builtins.readFile ./flatten-roms.py)
  );

  # One save root for every emulator. Each emulator keeps writing to its usual
  # path; emulation-saves-link moves that directory in here and leaves a symlink
  # behind, so all save data lives under a single configured folder.
  saveDirAbs =
    if lib.hasPrefix "~/" cfg.saveDir then
      "/home/${user}" + lib.removePrefix "~" cfg.saveDir
    else
      cfg.saveDir;

  hasPlat = p: cfg.platforms ? ${p} && cfg.platforms.${p}.enable;
  hasRetro = needsRetroarch;
  saveMappings =
    (lib.optional hasRetro {
      src = "/home/${user}/.config/retroarch/saves";
      dest = "retroarch/saves";
    })
    ++ (lib.optional (hasPlat "gc") {
      src = "/home/${user}/.local/share/dolphin-emu/GC";
      dest = "dolphin/GC";
    })
    ++ (lib.optional (hasPlat "wii") {
      src = "/home/${user}/.local/share/dolphin-emu/Wii/title";
      dest = "dolphin/Wii-title";
    })
    ++ (lib.optional (hasPlat "gc" || hasPlat "wii") {
      src = "/home/${user}/.local/share/dolphin-emu/GBA/Saves";
      dest = "dolphin/GBA-Saves";
    })
    ++ (lib.optional (hasPlat "switch") {
      src = "/home/${user}/.config/Ryujinx/bis/user/save";
      dest = "ryujinx/save";
    })
    ++ (lib.optional (hasPlat "ps2") {
      src = "/home/${user}/.config/PCSX2/memcards";
      dest = "pcsx2/memcards";
    });

  mappingLines = lib.concatMapStringsSep "\n" (m: "${m.src}|${m.dest}") saveMappings;

  # Ported from nix-big-picture's emulation-saves-link: newest-wins merge into
  # the destination, then replace the original path with a symlink. Never
  # deletes data: when both sides exist, the original folder is merged into the
  # destination and then moved aside to "<src>.pre-link-<timestamp>" (the merge
  # keeps whichever copy is newer, so the backup holds anything older). If the
  # merge or a move fails, the original is left untouched, the error is logged
  # and the service exits non-zero.
  linkSaves = pkgs.writeShellScript "emulation-saves-link" ''
    set -uo pipefail
    saveDir="${saveDirAbs}"
    stamp="$(date +%Y%m%d-%H%M%S)"
    failed=0
    fail() { echo "emulation-saves-link: $*" >&2; failed=1; }
    while IFS='|' read -r src destRel; do
      [ -z "$src" ] && continue
      dest="$saveDir/$destRel"
      mkdir -p "$(dirname "$dest")" "$(dirname "$src")"
      if [ -L "$src" ]; then mkdir -p "$dest"; continue; fi
      if [ -e "$src" ] && [ ! -d "$src" ]; then
        fail "$src exists and is not a directory; left as is"
        continue
      fi
      if [ -d "$dest" ]; then
        if [ -d "$src" ]; then
          if ! cp -au "$src/." "$dest/"; then
            fail "merging $src into $dest failed; $src left untouched"
            continue
          fi
          backup="$src.pre-link-$stamp"
          if ! mv "$src" "$backup"; then
            fail "could not move $src aside to $backup; left untouched"
            continue
          fi
          echo "emulation-saves-link: merged $src into $dest, original kept at $backup"
        fi
      else
        if [ -d "$src" ]; then
          if ! mv "$src" "$dest"; then
            fail "moving $src to $dest failed; check both paths"
            continue
          fi
        else
          mkdir -p "$dest"
        fi
      fi
      ln -s "$dest" "$src" || fail "could not link $src -> $dest"
    done <<'MAPPINGS'
    ${mappingLines}
    MAPPINGS
    exit "$failed"
  '';

  enabledPlatforms = lib.filterAttrs (key: _plat: cfg.platforms.${key}.enable) platforms;
  selectedEntries = lib.mapAttrsToList (
    key: _plat: selectedEntryFor cfg.platforms key
  ) enabledPlatforms;

  selectedCores = lib.unique (
    lib.concatMap (x: if x.retroarch or false then [ x.core ] else [ ]) selectedEntries
  );

  # Extra cores turned on under the RetroArch settings, merged with the ones
  # the platform choices above need so RetroArch is built exactly once.
  extraCores = lib.filter (n: cfg.retroarch.cores.${n}) (builtins.attrNames cfg.retroarch.cores);
  allCores = lib.unique (selectedCores ++ extraCores);

  # Shader presets offered by gaming.emulation.retroarch.settings.shader,
  # relative to libretro-shaders-slang's shaders_slang folder.
  retroarchShaders = {
    "sharp-bilinear" = "pixel-art-scaling/sharp-bilinear-simple.slangp";
    "crt" = "crt/crt-geom.slangp";
  };

  # RetroArch reads every setting as a string from its config file.
  raStr = v: if lib.isBool v then (if v then "true" else "false") else toString v;
  retroarchSettings = {
    video_driver = raStr cfg.retroarch.settings.videoDriver;
    video_fullscreen = raStr cfg.retroarch.settings.videoFullscreen;
    video_vsync = raStr cfg.retroarch.settings.videoVsync;
    video_smooth = raStr cfg.retroarch.settings.videoSmooth;
    video_threaded = raStr cfg.retroarch.settings.videoThreaded;
    audio_driver = raStr cfg.retroarch.settings.audioDriver;
    audio_volume = raStr cfg.retroarch.settings.audioVolume;
    # RetroArch's key is audio_mute_enable; "audio_mute" was ignored, so a
    # mute toggled in game stuck (saved on exit) and games had no sound.
    audio_mute_enable = raStr cfg.retroarch.settings.audioMute;
    menu_driver = raStr cfg.retroarch.settings.menuDriver;
    menu_scale_factor = raStr cfg.retroarch.settings.menuScaleFactor;
    menu_show_core_updater = raStr cfg.retroarch.settings.menuShowCoreUpdater;
    input_max_users = raStr cfg.retroarch.settings.inputMaxUsers;
    netplay_nickname = raStr cfg.retroarch.settings.netplayNickname;
    rewind_enable = raStr cfg.retroarch.settings.rewindEnable;
    autosave_interval = raStr cfg.retroarch.settings.autosaveInterval;
    savestate_auto_index = raStr cfg.retroarch.settings.savestateAutoIndex;
    config_save_on_exit = raStr cfg.retroarch.settings.configSaveOnExit;
    threaded_data_runloop_enable = raStr cfg.retroarch.settings.threadedDataRunloop;
    log_verbosity = raStr cfg.retroarch.settings.logVerbosity;
    # The shader itself comes from config/global.slangp (below); this only
    # switches shaders on.
    video_shader_enable = raStr (cfg.retroarch.settings.shader != "none");
    # Preemptive frames: re-run the last frame only when the input changed,
    # cutting a frame of latency for far less CPU than classic run-ahead.
    preemptive_frames_enable = raStr cfg.retroarch.settings.preemptiveFrames;
    run_ahead_enabled = raStr false;
    # Vulkan swapchain depth: 2 shows each frame one refresh sooner than 3.
    video_max_swapchain_images = raStr cfg.retroarch.settings.maxSwapchainImages;
    # Wait as long as each frame's spare time allows before running the core,
    # so input read then is fresher; backs off on its own when a core is heavy.
    video_frame_delay_auto = raStr cfg.retroarch.settings.frameDelayAuto;
    run_ahead_frames = raStr 1;
    # Apply a game's own cheat file (cheats/<core>/<game>.cht) at load: that is
    # how the DS widescreen variants (ds-widescreen.nix) get their hack.
    apply_cheats_after_load = raStr true;
    # No "Configuration override loaded." toast on every game start (the
    # per-core overrides above load each time); other toasts stay.
    notification_show_config_override_load = raStr false;
    # Open the file browser at the shared ROM root, so every system's folder is
    # one step away -- same intent as the GameCube/Wii paths gaming/emulation/dolphin.nix
    # folds into Dolphin's game list.
    rgui_browser_directory = raStr romRoot;

    # Auto-map a known controller the moment it's detected. Not a user
    # setting -- there's nothing to choose here, it's wiring the
    # `retroarch-joypad-autoconfig` profile database (a separate nixpkgs
    # package; the RetroArch derivation itself doesn't bundle it) into the
    # joypad driver's profile lookup (udev or sdl2), which the wrapper otherwise
    # leaves unset. A manual remap saved from RetroArch's own Controls menu
    # is written to the user's own remap directory and takes precedence over
    # this from then on, so this only ever sets the *default*.
    input_autodetect_enable = raStr true;
    input_joypad_driver = cfg.retroarch.settings.joypadDriver;
    joypad_autoconfig_dir = "${pkgs.retroarch-joypad-autoconfig}/share/libretro/autoconfig/${cfg.retroarch.settings.joypadDriver}";
  }
  # Player N = controller N-1. RetroArch saves these on exit, and a stale value
  # (player 1 on index 1, left from when a pad showed up twice) silently left
  # player 1 with no controller.
  // lib.listToAttrs (
    map (n: lib.nameValuePair "input_player${toString n}_joypad_index" (toString (n - 1))) (
      lib.range 1 8
    )
  );

  # One wrapped RetroArch carrying every needed core plus the settings above.
  # primeOffload: runs it on the dGPU on a PRIME laptop (modules/core/prime-offload-games.nix).
  retroarchPkg = pkgs.primeOffload (
    pkgs.retroarch-bare.wrapper {
      cores = map (n: pkgs.libretro.${n}) allCores;
      settings = retroarchSettings;
    }
  );

  # Install it when a platform uses a core, an extra core is on, or the
  # front-end is asked for directly.
  needsRetroarch = cfg.retroarch.enable || allCores != [ ];

  # When the shared module owns the install, keep Gopher64's platform entry
  # here for launcher / RetroAchievements wiring but skip its package so it
  # isn't installed twice.
  standalonePkgs = map (x: x.pkg) (lib.filter (x: !(x.retroarch or false)) selectedEntries);

  # RetroAchievements-capable clients that are actually installed: any chosen
  # RetroArch core (or the front-end itself), plus the standalone emulators
  # that support RetroAchievements. Consumed by
  # gaming/emulation/retroachievements.nix, which patches each client's own config.
  raClient =
    entry:
    if entry.retroarch or false then
      "retroarch"
    else
      {
        Dolphin = "dolphin";
        Gopher64 = "gopher64";
        DuckStation = "duckstation";
        PCSX2 = "pcsx2";
        PPSSPP = "ppsspp";
        Flycast = "flycast";
      }
      .${entry.name} or null;
  raClients = lib.unique (
    (lib.optional needsRetroarch "retroarch")
    ++ (lib.filter (x: x != null) (map raClient selectedEntries))
  );

in
{
  imports = [
    ./retroarch.nix
    ./mods.nix
    ./menu-settings.nix
    ./dolphin.nix
    ./pcsx2.nix
    ./ppsspp.nix
    ./duckstation.nix
    ./azahar.nix
    ./rpcs3.nix
    ./ryujinx.nix
    ./switch2.nix
    ./split-screen.nix
    ./ds-widescreen.nix
    ./cemu.nix
    ./cemu-graphicpacks.nix
    ./retroachievements.nix
    ./gopher64-controllers.nix
    ./gopher64-version.nix
    ./libretro-fixes.nix
    ./gopher64-settings.nix
  ];

  options.gaming.emulation = {
    bundle = mkOption {
      type = types.enum (
        [
          "none"
          "all"
        ]
        ++ builtins.attrNames bundleLabels
      );
      default = "none";
      description = "Which group of consoles to show. Pick a bundle to reveal its platforms, or all for everything.";
    };

    saveDir = mkOption {
      type = types.str;
      default = "~/Games/Saves";
      description = "One folder that holds every emulator's save data. Each emulator keeps using its usual path; that path is moved here and symlinked back, so all saves live in one place.";
    };

    retroarchPackage = mkOption {
      type = types.nullOr types.package;
      default = null;
      internal = true;
      visible = false;
      description = "The configured RetroArch wrapper, shared with other modules so every core launch uses the same declarative autoconfig settings.";
    };

    platforms = lib.mapAttrs (
      _key: plat:
      {
        enable = mkEnableOption "${plat.label} emulation" // {
          default = false;
        };
      }
      // lib.optionalAttrs (builtins.length plat.emulators > 1) {
        emulator = mkOption {
          type = types.enum (map (x: x.name) plat.emulators);
          default = (builtins.head plat.emulators).name;
          description = "Which emulator to use for ${plat.label}.";
        };
      }
    ) platforms;
  };

  config = {
    # Shared with Big Picture: cores launched there must use this same wrapper,
    # not nixpkgs' stock RetroArch with no autodetect settings.
    gaming.emulation.retroarchPackage = lib.mkIf needsRetroarch retroarchPkg;

    # Which installed clients gaming/emulation/retroachievements.nix signs in.
    gaming.emulation.retroachievements.clients = raClients;

    # RetroArch's global shader preset: the auto preset it loads for every
    # core and game unless a core- or game-specific one (saved from its own
    # Shaders menu) exists. It only references a preset in the store.
    gaming.home.files.".config/retroarch/config/global.slangp".text =
      lib.mkIf (needsRetroarch && cfg.retroarch.settings.shader != "none")
        ''
          #reference "${pkgs.libretro-shaders-slang}/share/libretro/shaders/shaders_slang/${
            retroarchShaders.${cfg.retroarch.settings.shader}
          }"
        '';

    # Core options (gaming.emulation.retroarch.coreOptions) into each core's
    # override file, config/<core>/<core>.opt, which beats the global one,
    # and into any per-game <game>.opt beside it (those beat the core file;
    # ds-screens writes one per DS game, copied from the core file at the
    # time, so an old copy kept melonDS at 1x). Only the named keys change;
    # the rest of each file stays as it was.
    gaming.home.activation.retroarchCoreOptions =
      lib.mkIf (needsRetroarch && cfg.retroarch.coreOptions != { })
        (
          lib.concatStrings (
            lib.mapAttrsToList (
              core: opts:
              let
                d = "$HOME/.config/retroarch/config/${core}";
              in
              ''
                mkdir -p "${d}"; touch "${d}/${core}.opt"
                for f in "${d}"/*.opt; do
              ''
              + lib.concatStrings (
                lib.mapAttrsToList (key: value: ''
                  ${pkgs.gnused}/bin/sed -i '/^${key} = /d' "$f"
                  echo '${key} = "${value}"' >> "$f"
                '') opts
              )
              + ''
                done
              ''
            ) cfg.retroarch.coreOptions
          )
        );

    # Per-core RetroArch settings (gaming.emulation.retroarch.coreSettings)
    # into config/<core>/<core>.cfg, the core override RetroArch loads over
    # retroarch.cfg. Only the named keys change.
    gaming.home.activation.retroarchCoreSettings =
      lib.mkIf (needsRetroarch && cfg.retroarch.coreSettings != { })
        (
          lib.concatStrings (
            lib.mapAttrsToList (
              core: opts:
              let
                f = "$HOME/.config/retroarch/config/${core}/${core}.cfg";
              in
              ''
                mkdir -p "$(dirname "${f}")"; touch "${f}"
              ''
              + lib.concatStrings (
                lib.mapAttrsToList (key: value: ''
                  ${pkgs.gnused}/bin/sed -i '/^${key} = /d' "${f}"
                  echo '${key} = "${value}"' >> "${f}"
                '') opts
              )
            ) cfg.retroarch.coreSettings
          )
        );

    # Standalone emulators, plus RetroArch once if any selected entry is a core.
    # `flatten-roms` is always present (part of the general emulation setup).
    environment.systemPackages = [
      flattenRoms
    ]
    ++ standalonePkgs
    ++ (lib.optional needsRetroarch retroarchPkg);

    # ROM folders: the ROM root plus one folder per enabled platform.
    systemd.tmpfiles.rules = [
      "d ${romRoot} 0755 ${user} users -"
    ]
    ++ [ "d ${saveDirAbs} 0755 ${user} users -" ]
    ++ (lib.mapAttrsToList (
      _key: plat: "d ${romRoot}/${plat.dir} 0755 ${user} users -"
    ) enabledPlatforms);

    # One-shot: consolidate every emulator's save directory under the
    # configured save folder (saves live in one place, symlinks keep the
    # emulators writing to their usual paths). Idempotent; safe to re-run.
    systemd.user.services.emulation-saves-link = lib.mkIf (saveMappings != [ ]) {
      description = "Consolidate emulator save directories under the save folder";
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = linkSaves;
        TimeoutStartSec = "5min";
      };
    };
  };
}
