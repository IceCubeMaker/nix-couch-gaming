# modules/emulation/azahar.nix
# Azahar's own settings, exposed to the Setup Manager and merged into
# ~/.config/azahar-emu/qt-config.ini on every rebuild. Per-game configs and the
# emulated SD card are separate and never touched.
# Options: gaming.emulation.azahar.settings.*  — gaming.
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
  az = cfg.azahar.settings;

  running = cfg.platforms.n3ds.enable;
  # Not just n3ds.enable: see gaming/emulation/cemu.nix's req for why the bundle
  # needs to be checked too, not just the platform's own stale enable value.
  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.n3ds.enable";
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
    subcategory = "Emulation/Nintendo/Nintendo 3DS/Settings";
    requires = req;
  };

  # Nested under the 3DS platform itself -- see gaming/emulation/cemu.nix's
  # subcategory comment for why.

  ini = target: raw: "ini\t${home}/.config/azahar-emu/qt-config.ini\t${target}\t${raw}\t";
  b = v: if v then "true" else "false";
  pick = map: label: toString map.${label};

  graphicsApis = {
    "OpenGL" = 1;
    "Vulkan" = 2;
    "Software" = 0;
  };
  textureFilters = {
    "No Filter" = 0;
    "Anime4K" = 1;
    "Bicubic" = 2;
    "ScaleForce" = 3;
    "xBRZ" = 4;
    "MMPX" = 5;
  };
  audioModes = {
    "HLE" = 0;
    "LLE" = 1;
    "LLE (multithreaded)" = 2;
  };

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: graphics API, CPU, system model, audio and full screen are what keeps Azahar working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  azaharOptions = options.gaming.emulation.azahar.settings;
  menuSettings = {
    resolutionFactor = v: [ (ini "Renderer::resolution_factor" (toString v)) ];
    integerScaling = v: [ (ini "Renderer::use_integer_scaling" (b v)) ];
    vsync = v: [ (ini "Renderer::use_vsync" (b v)) ];
    textureFilter = v: [ (ini "Renderer::texture_filter" (pick textureFilters v)) ];
    asyncShaders = v: [ (ini "Renderer::async_shader_compilation" (b v)) ];
    diskShaderCache = v: [ (ini "Renderer::use_disk_shader_cache" (b v)) ];
    customTextures = v: [ (ini "Utility::custom_textures" (b v)) ];
  };
  # Menu values for settings whose type doesn't list them.
  menuValues = {
    resolutionFactor = [
      1
      2
      3
      4
      5
      6
    ];
  };
  menuSetting = ms.of { prefix = "azahar"; current = az; options = azaharOptions; inherit menuValues; };

  spec = pkgs.writeText "azahar-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (ini "Renderer::graphics_api" (pick graphicsApis az.graphicsApi))
        (ini "Core::use_cpu_jit" (b az.cpuJit))
        (ini "Core::cpu_clock_percentage" (toString az.cpuClock))
        (ini "System::is_new_3ds" (b az.new3ds))
        (ini "Audio::audio_emulation" (pick audioModes az.audioEmulation))
        (ini "Audio::enable_audio_stretching" (b az.audioStretching))
        (ini "UI::fullscreen" (b az.fullscreen))
        (ini "Miscellaneous::enable_gamemode" (b az.gameMode))
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.azahar.settings = {
    graphicsApi = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames graphicsApis);
      choices = builtins.attrNames graphicsApis;
      default = "OpenGL";
      label = "Graphics backend";
      description = "How Azahar draws the picture. Vulkan is often faster; OpenGL is the safe default.";
      order = 1;
    };

    resolutionFactor = mk {
      kind = "int";
      type = types.int;
      default = 1;
      label = "Internal resolution";
      description = "Render scale. 1 is native; higher numbers look sharper and need a stronger GPU.";
      order = 2;
    };

    integerScaling = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Integer scaling";
      description = "Scale only by whole numbers, keeping pixels crisp at the cost of some screen space.";
      order = 3;
    };

    vsync = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "VSync";
      description = "Sync drawing to the monitor to stop screen tearing.";
      order = 4;
    };

    textureFilter = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames textureFilters);
      choices = builtins.attrNames textureFilters;
      default = "No Filter";
      label = "Texture filter";
      description = "Optional texture sharpening filters. No Filter matches the original console.";
      order = 5;
    };

    asyncShaders = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Asynchronous shaders";
      description = "Build shaders in the background to reduce stutter, at a small risk of visual glitches.";
      order = 6;
    };

    diskShaderCache = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Store shaders";
      description = "Keep compiled shaders on disk so later runs avoid stutter. Leave on.";
      order = 7;
    };

    cpuJit = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "CPU JIT";
      description = "Translate the 3DS CPU on the fly for much better speed. Leave on unless a game misbehaves.";
      order = 8;
    };

    cpuClock = mk {
      kind = "int";
      type = types.int;
      default = 100;
      label = "CPU clock (%)";
      description = "Emulated CPU speed. 100 is real hardware; a little higher can smooth out slow games.";
      order = 9;
    };

    new3ds = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "New 3DS mode";
      description = "Emulate the faster New 3DS, which some games require. Turn off to match an original 3DS.";
      order = 10;
    };

    audioEmulation = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames audioModes);
      choices = builtins.attrNames audioModes;
      default = "HLE";
      label = "Audio emulation";
      description = "How the 3DS sound chip is run. HLE is fast and accurate enough for most games.";
      order = 11;
    };

    audioStretching = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Audio stretching";
      description = "Adjust audio speed with the emulation so sound stays in sync.";
      order = 12;
    };

    fullscreen = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Start full screen";
      description = "Open games full screen instead of in a window.";
      order = 13;
    };

    gameMode = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "GameMode";
      description = "Ask the system for a performance boost while the game runs.";
      order = 14;
    };

    customTextures = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "HD texture packs";
      description = "Load texture packs from load/textures/<title ID>/ in Azahar's data folder (~/.local/share/azahar-emu), loaded in the background.";
      order = 15;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.azahar = {
      title = "Nintendo 3DS (Azahar)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = azaharOptions.${name}; })
      ) menuSettings;
    };

    gaming.home.activation.emulationAzaharSettings = ''
      export PATH="${
        lib.makeBinPath [
          pkgs.crudini
          pkgs.lua5_3
          pkgs.coreutils
        ]
      }:$PATH"
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation/emulation-settings.lua} ${spec}
    '';
  };
}
