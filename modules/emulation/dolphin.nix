# modules/emulation/dolphin.nix
# Dolphin's own settings, exposed to the Setup Manager and merged into
# ~/.config/dolphin-emu/*.ini on every rebuild. Only the keys named here are
# touched -- controller bindings, window state and any game-list paths the user
# added by hand are left alone; the GameCube/Wii ROM folders are folded into the
# game-list paths automatically (the ISOPath inilist lines below).
# Options: gaming.emulation.dolphin.settings.*  — gaming.
{
  config,
  options,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption types;
  cfg = config.gaming.emulation;
  user = config.gaming.user;
  home = "/home/${user}";
  ds = cfg.dolphin.settings;

  # The shared ROM root (same computation modules/emulation/emulation.nix uses), and the
  # GameCube/Wii folder names taken from the platform table so they can't drift.
  gamesDirAbs = config.gaming.gamesPath;
  platformData = import ./platforms.nix { inherit lib pkgs; };
  romDir = key: "${gamesDirAbs}/ROMs/${platformData.platforms.${key}.dir}";

  # Settings only matter when a platform that uses Dolphin is on.
  running = cfg.platforms.gc.enable || cfg.platforms.wii.enable;
  # The bundle check is needed here too -- see gaming/emulation/cemu.nix's req.
  req = {
    op = "and";
    args = [
      {
        op = "or";
        args = [
          {
            op = "truthy";
            path = "gaming.emulation.platforms.gc.enable";
          }
          {
            op = "truthy";
            path = "gaming.emulation.platforms.wii.enable";
          }
        ];
      }
      {
        op = "in";
        path = "gaming.emulation.bundle";
        values = [
          "all"
          "nintendo"
        ];
      }
    ];
  };

  mk = import ./mk-setting.nix {
    inherit lib mkOption;
    subcategory = "Emulation/Nintendo/GameCube/Dolphin Settings";
    requires = req;
  };

  # Dolphin is the sole emulator for *two* platforms (GameCube and
  # Wii), so unlike every other per-emulator settings module it can't
  # nest under one platform's own subcategory unambiguously -- an
  # option has exactly one subcategory. Homed under GameCube (listed
  # first) rather than left as a top-level "Emulation/Dolphin" sibling
  # of every bundle; "Dolphin Settings" (not bare "Settings") signals
  # it covers Wii too. See gaming/emulation/cemu.nix's subcategory comment
  # for why nesting under a platform matters at all.

  ini =
    file: target: raw:
    "ini\t${home}/.config/dolphin-emu/${file}\t${target}\t${raw}\t";
  inilist =
    file: target: raw:
    "inilist\t${home}/.config/dolphin-emu/${file}\t${target}\t${raw}\t";
  b = v: if v then "True" else "False";
  pick = map: label: toString map.${label};

  renderers = {
    "OpenGL" = "OGL";
    "Vulkan" = "Vulkan";
    "Software Renderer" = "Software Renderer";
    "Null" = "Null";
  };
  msaa = {
    "1x" = 1;
    "2x" = 2;
    "4x" = 4;
    "8x" = 8;
  };
  aspect = {
    "Auto" = 0;
    "Force 16:9" = 1;
    "Force 4:3" = 2;
    "Stretch" = 3;
  };
  aniso = {
    "Default" = -1;
    "1x" = 0;
    "2x" = 1;
    "4x" = 2;
    "8x" = 3;
    "16x" = 4;
  };
  shaderModes = {
    "Synchronous" = 0;
    "Synchronous (Ubershaders)" = 1;
    "Asynchronous (Ubershaders)" = 2;
    "Asynchronous (Skip Drawing)" = 3;
  };

  # 16:9 Gecko codes Dolphin itself ships (Sys/GameSettings) for 4:3 games,
  # by disc ID, all on its RetroAchievements-verified list (so they also run
  # in hardcore mode). Only the names: the code bodies come from Dolphin.
  # Unlike the global widescreen hack these widen the camera the way the
  # game expects, without stretched HUDs or objects culled at the edges.
  widescreenTable = {
    GAFE01 = [ "16:9 Widescreen" ]; # Animal Crossing
    GKYE01 = [ "16:9 Widescreen" ]; # Kirby Air Ride
    GZLE01 = [ "16:9 Widescreen" ]; # The Wind Waker
    GZ2E01 = [ "16:9 Widescreen v2" ]; # Twilight Princess (GC)
    GM4E01 = [
      "16:9 Widescreen v2"
      "16:9 Menu Backgrounds Add-On"
    ]; # Mario Kart: Double Dash!!
    GMPE01 = [ "16:9 Widescreen" ]; # Mario Party 4
    GP5E01 = [ "16:9 Widescreen" ]; # Mario Party 5
    GP6E01 = [ "16:9 Widescreen" ]; # Mario Party 6
    G8ME01 = [ "16:9 Aspect Ratio Fix - Normal HUD" ]; # Paper Mario: TTYD
    GPVE01 = [ "16:9 Widescreen" ]; # Pikmin 2
    GXXE01 = [ "16:9 Widescreen" ]; # Pokemon XD
    RM8E01 = [ "16:9 Widescreen" ]; # Mario Party 8 (4:3 even on Wii)
  };

  # Per-game settings merged into GameSettings/<ID>.ini: the widescreen
  # codes (with 16:9 output forced for those games) plus gameSettings.
  gameSpec =
    lib.zipAttrsWith
      (_: vs: {
        gecko = lib.unique (lib.concatMap (v: v.gecko or [ ]) vs);
        video = lib.foldl' (a: v: a // (v.video or { })) { } vs;
      })
      [
        (lib.optionalAttrs ds.widescreenCodes (
          lib.mapAttrs (_: codes: {
            gecko = codes;
            video.AspectRatio = "1";
          }) widescreenTable
        ))
        cfg.dolphin.gameSettings
      ];
  geckoUsed = lib.any (g: g.gecko != [ ]) (builtins.attrValues gameSpec);
  gameSpecFile = pkgs.writeText "dolphin-game-settings.json" (builtins.toJSON gameSpec);

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: renderer, fullscreen,
  # audio and controller ports are what keeps Dolphin working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  dolphinOptions = options.gaming.emulation.dolphin.settings;
  menuSettings = {
    dualCore = v: [ (ini "Dolphin.ini" "Core::CPUThread" (b v)) ];
    vsync = v: [ (ini "GFX.ini" "Hardware::VSync" (b v)) ];
    internalResolution = v: [ (ini "GFX.ini" "Settings::InternalResolution" (toString v)) ];
    msaa = v: [ (ini "GFX.ini" "Settings::MSAA" (pick msaa v)) ];
    aspectRatio = v: [ (ini "GFX.ini" "Settings::AspectRatio" (pick aspect v)) ];
    anisotropy = v: [ (ini "GFX.ini" "Enhancements::MaxAnisotropy" (pick aniso v)) ];
    shaderCache = v: [ (ini "GFX.ini" "Settings::ShaderCache" (b v)) ];
    hiresTextures = v: [
      (ini "GFX.ini" "Settings::HiresTextures" (b v))
      (ini "GFX.ini" "Settings::CacheHiresTextures" (b v))
    ];
    fastDepth = v: [ (ini "GFX.ini" "Settings::FastDepthCalc" (b v)) ];
    shaderCompilation = v: [ (ini "GFX.ini" "Settings::ShaderCompilationMode" (pick shaderModes v)) ];
    precompileShaders = v: [ (ini "GFX.ini" "Settings::WaitForShadersBeforeStarting" (b v)) ];
    widescreenHack = v: [ (ini "GFX.ini" "Settings::wideScreenHack" (b v)) ];
    crop = v: [ (ini "GFX.ini" "Settings::Crop" (b v)) ];
  };
  # Menu values for settings whose type doesn't list them.
  menuValues = {
    internalResolution = [
      1
      2
      3
      4
      5
      6
      8
    ];
  };
  menuSetting = ms.of { prefix = "dolphin"; current = ds; options = dolphinOptions; inherit menuValues; };

  spec = pkgs.writeText "dolphin-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (ini "Dolphin.ini" "Core::GFXBackend" renderers.${ds.renderer})
        (ini "Dolphin.ini" "Display::Fullscreen" (b ds.fullscreen))
        (ini "Dolphin.ini" "DSP::Backend" ds.audioBackend)
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
      # Gecko codes only run with cheats on; left alone when none are declared.
      ++ lib.optional geckoUsed (ini "Dolphin.ini" "Core::EnableCheats" "True")
      # GameCube ports 1..N hold a standard controller (SI device 6), the rest
      # none (0), so N players can join; bigpicture-controller-prep binds a pad
      # to each connected port.
      ++
        map
          (i: ini "Dolphin.ini" "Core::SIDevice${toString i}" (if i < ds.gcControllerPorts then "6" else "0"))
          [
            0
            1
            2
            3
          ]
      ++ [
        # Fold the GameCube/Wii ROM folders into Dolphin's game-list paths. Added
        # once (idempotent); paths the user added in the UI are kept as-is.
        (inilist "Dolphin.ini" "General::ISOPaths::ISOPath" (romDir "gc"))
        (inilist "Dolphin.ini" "General::ISOPaths::ISOPath" (romDir "wii"))
      ]
    )
  );
in
{
  options.gaming.emulation.dolphin.gameSettings = mkOption {
    type = types.attrsOf (
      types.submodule {
        options = {
          gecko = mkOption {
            type = types.listOf types.str;
            default = [ ];
            description = "Names of Gecko codes to switch on (without the leading $), as listed in the game's Properties -> Gecko Codes.";
          };
          video = mkOption {
            type = types.attrsOf types.str;
            default = { };
            description = "[Video_Settings] keys for this game, e.g. { AspectRatio = \"1\"; } (Force 16:9).";
          };
        };
      }
    );
    default = { };
    example = {
      GM8E01.video.wideScreenHack = "True";
    };
    description = "Per-game Dolphin settings by disc ID, merged into GameSettings/<ID>.ini: codes are only added, never removed, so codes added by hand stay.";
  };

  options.gaming.emulation.dolphin.settings = {
    gcControllerPorts = mk {
      kind = "int";
      type = types.ints.between 1 4;
      default = 2;
      label = "GameCube controller ports";
      description = "How many GameCube ports have a controller plugged in (players who can join).";
      order = 12;
    };

    renderer = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames renderers);
      choices = builtins.attrNames renderers;
      default = "OpenGL";
      label = "Graphics backend";
      description = "How Dolphin draws the picture. Vulkan is usually fastest on a modern GPU; OpenGL is the safe default.";
      order = 1;
    };

    fullscreen = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Start full screen";
      description = "Open games full screen instead of in a window.";
      order = 2;
    };

    dualCore = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Dual core";
      description = "Use a second CPU core for faster emulation. A few games are unstable with this on.";
      order = 3;
    };

    audioBackend = mk {
      kind = "enum";
      type = types.enum [
        "Cubeb"
        "PulseAudio"
        "ALSA"
        "No Audio"
      ];
      choices = [
        "Cubeb"
        "PulseAudio"
        "ALSA"
        "No Audio"
      ];
      default = "Cubeb";
      label = "Audio backend";
      description = "How Dolphin sends sound to the system. Cubeb is the safe default.";
      order = 4;
    };

    vsync = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "VSync";
      description = "Sync drawing to the monitor to stop screen tearing. Off gives slightly lower input lag.";
      order = 5;
    };

    internalResolution = mk {
      kind = "int";
      type = types.int;
      default = 1;
      label = "Internal resolution";
      description = "Render scale. 1 is native; 2, 3 and 4 look sharper and cost more. Higher values need a stronger GPU.";
      order = 6;
    };

    msaa = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames msaa);
      choices = builtins.attrNames msaa;
      default = "1x";
      label = "Anti-aliasing";
      description = "Smooth jagged edges. Off (1x) is fastest; 2x-8x cost progressively more.";
      order = 7;
    };

    aspectRatio = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames aspect);
      choices = builtins.attrNames aspect;
      default = "Auto";
      label = "Aspect ratio";
      description = "The shape of the picture. Auto follows the game; 16:9 widescreen and 4:3 are available as overrides.";
      order = 8;
    };

    anisotropy = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames aniso);
      choices = builtins.attrNames aniso;
      default = "Default";
      label = "Anisotropic filtering";
      description = "Sharpen receding textures. Default lets each game decide; 2x-16x force it on.";
      order = 9;
    };

    hiresTextures = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Load custom textures";
      description = "Use HD texture packs from Dolphin's Load/Textures folder. Without this a pack installed by the mod manager sits there doing nothing. Costs VRAM and some load time; the cache keeps it from stuttering mid-game.";
      order = 10;
    };

    shaderCache = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Store shaders";
      description = "Keep compiled shaders on disk so later runs avoid stutter. Leave on.";
      order = 10;
    };

    fastDepth = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Fast depth calculation";
      description = "A speed-up that is correct for nearly every game. Turn off only if a game shows depth glitches.";
      order = 11;
    };

    shaderCompilation = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames shaderModes);
      choices = builtins.attrNames shaderModes;
      default = "Synchronous";
      label = "Shader compilation";
      description = "How new shaders are built. Synchronous (Dolphin's default) pauses the game until each one is ready, which is the stutter the first time an effect appears. Asynchronous (Ubershaders) draws with a slower catch-all shader meanwhile: no stutter, a little more GPU load.";
      order = 12;
    };

    precompileShaders = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Compile shaders before starting";
      description = "Build every shader already known (from the shader cache) while the game loads, so they don't compile mid-game. Longer loading, smoother play.";
      order = 13;
    };

    widescreenCodes = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Widescreen codes";
      description = "Switch on the 16:9 codes Dolphin ships for 4:3 games (Wind Waker, Twilight Princess, Kirby Air Ride, Mario Kart: Double Dash!!, Paper Mario: TTYD, Pikmin 2, Mario Party 4-6 and 8, ...) and show those games in 16:9. Better than the widescreen hack where a code exists; also turns on Dolphin's cheat support, which the codes need.";
      order = 15;
    };

    widescreenHack = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Widescreen hack";
      description = "Render 4:3 games in 16:9 by widening the camera. Fills a modern screen, but some games show their HUD stretched or objects popping in at the edges.";
      order = 14;
    };

    crop = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Crop overscan";
      description = "Cut off the black overscan border many games draw around the picture, so it fills more of the screen.";
      order = 15;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.dolphin = {
      title = "GameCube & Wii (Dolphin)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = dolphinOptions.${name}; })
      ) menuSettings;
    };

    gaming.home.activation.emulationDolphinSettings = ''
      export PATH="${
        lib.makeBinPath [
          pkgs.crudini
          pkgs.lua5_3
          pkgs.coreutils
        ]
      }:$PATH"
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation/emulation-settings.lua} ${spec}
      ${lib.optionalString (gameSpec != { })
        "${pkgs.python3}/bin/python3 -I ${../../scripts/emulation/dolphin-game-settings.py} ${gameSpecFile} ${home}/.local/share/dolphin-emu/GameSettings"
      }
    '';
  };
}
