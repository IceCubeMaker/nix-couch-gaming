# modules/emulation/ppsspp.nix
# PPSSPP's own settings, exposed to the Setup Manager and merged into
# ~/.config/ppsspp/PSP/SYSTEM/ppsspp.ini on every rebuild. Controller bindings
# live in a sibling file and are never touched.
# Options: gaming.emulation.ppsspp.settings.*  — gaming.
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
  ps = cfg.ppsspp.settings;

  running = cfg.platforms.psp.enable;
  # Not just psp.enable: see gaming/emulation/cemu.nix's req for why the bundle
  # needs to be checked too, not just the platform's own stale enable value.
  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.psp.enable";
      }
      {
        op = "in";
        path = "gaming.emulation.bundle";
        values = [
          "all"
          "sony"
        ];
      }
    ];
  };

  mk = import ./mk-setting.nix {
    inherit lib mkOption;
    subcategory = "Emulation/Sony/PSP/Settings";
    requires = req;
  };

  # Nested under the PSP platform itself -- see gaming/emulation/cemu.nix's
  # subcategory comment for why.

  ini = target: raw: "ini\t${home}/.config/ppsspp/PSP/SYSTEM/ppsspp.ini\t${target}\t${raw}\t";
  b = v: if v then "True" else "False";
  pick = map: label: toString map.${label};

  backends = {
    "OpenGL" = 0;
    "Vulkan" = 3;
  };
  textureFilters = {
    "Auto" = 1;
    "Nearest" = 2;
    "Linear" = 3;
    "Auto (max)" = 4;
  };
  aniso = {
    "Off" = 0;
    "2x" = 2;
    "4x" = 4;
    "8x" = 8;
    "16x" = 16;
  };
  cpuCores = {
    "Interpreter" = 0;
    "JIT" = 1;
    "IR Interpreter" = 2;
    "JIT IR" = 3;
  };

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: graphics backend, full screen, threading, CPU core and sound are what keeps PPSSPP working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  ppssppOptions = options.gaming.emulation.ppsspp.settings;
  menuSettings = {
    internalResolution = v: [ (ini "Graphics::InternalResolution" (toString v)) ];
    vsync = v: [ (ini "Graphics::VerticalSync" (b v)) ];
    crop16x9 = v: [ (ini "Graphics::DisplayCropTo16x9" (b v)) ];
    frameSkip = v: [ (ini "Graphics::FrameSkip" (toString v)) ];
    autoFrameSkip = v: [ (ini "Graphics::AutoFrameSkip" (b v)) ];
    textureFiltering = v: [ (ini "Graphics::TextureFiltering" (pick textureFilters v)) ];
    anisotropy = v: [ (ini "Graphics::AnisotropyLevel" (pick aniso v)) ];
    shaderCache = v: [ (ini "Graphics::ShaderCache" (b v)) ];
  };
  # Menu values for settings whose type doesn't list them.
  menuValues = {
    internalResolution = [
      0
      1
      2
      3
      4
      5
      6
      8
      10
    ];
    frameSkip = [
      0
      1
      2
      3
    ];
  };
  menuSetting = name: {
    id = "ppsspp.${name}";
    current = ps.${name};
    values = menuValues.${name} or (ms.valuesOfOption ppssppOptions.${name});
  };

  spec = pkgs.writeText "ppsspp-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (ini "Graphics::GraphicsBackend" (pick backends ps.backend))
        (ini "Graphics::FullScreen" (b ps.fullscreen))
        (ini "Graphics::MultiThreading" (b ps.multiThreading))
        (ini "Graphics::InflightFrames" (toString ps.inflightFrames))
        (ini "CPU::CPUCore" (pick cpuCores ps.cpuCore))
        (ini "CPU::FastMemory" (b ps.fastMemory))
        (ini "Sound::Enable" (b ps.soundEnable))
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.ppsspp.settings = {
    backend = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames backends);
      choices = builtins.attrNames backends;
      default = "OpenGL";
      label = "Graphics backend";
      description = "How PPSSPP draws the picture. Vulkan is often faster; OpenGL is the safe default.";
      order = 1;
    };

    internalResolution = mk {
      kind = "int";
      type = types.int;
      default = 0;
      label = "Internal resolution";
      description = "Render scale, where 0 is automatic and 1 is native. Higher numbers look sharper and cost more.";
      order = 2;
    };

    vsync = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "VSync";
      description = "Sync drawing to the monitor to stop screen tearing.";
      order = 3;
    };

    fullscreen = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Start full screen";
      description = "Open games full screen instead of in a window.";
      order = 4;
    };

    crop16x9 = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Crop to 16:9";
      description = "Remove the black bars some games draw, filling a widescreen display.";
      order = 5;
    };

    frameSkip = mk {
      kind = "int";
      type = types.int;
      default = 0;
      label = "Frames to skip";
      description = "Skip this many frames when the game cannot keep up. 0 keeps everything smooth.";
      order = 6;
    };

    autoFrameSkip = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Automatic frame skipping";
      description = "Let PPSSPP skip frames on its own when a game runs slowly.";
      order = 7;
    };

    textureFiltering = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames textureFilters);
      choices = builtins.attrNames textureFilters;
      default = "Auto";
      label = "Texture filtering";
      description = "How textures are smoothed when scaled up. Auto is a good match for most games.";
      order = 8;
    };

    anisotropy = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames aniso);
      choices = builtins.attrNames aniso;
      default = "4x";
      label = "Anisotropic filtering";
      description = "Sharpen receding textures. Off is fastest; 4x is a good middle ground.";
      order = 9;
    };

    shaderCache = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Store shaders";
      description = "Keep compiled shaders on disk so later runs avoid stutter. Leave on.";
      order = 10;
    };

    multiThreading = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Multi-threading";
      description = "Spread rendering work across CPU cores. Leave on for better speed.";
      order = 11;
    };

    inflightFrames = mk {
      kind = "int";
      type = types.int;
      default = 2;
      label = "Frames in flight";
      description = "How many frames the GPU may queue. 2 is balanced; 1 lowers latency, 3 can smooth pace.";
      order = 12;
    };

    cpuCore = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames cpuCores);
      choices = builtins.attrNames cpuCores;
      default = "JIT";
      label = "CPU core";
      description = "How the PSP CPU is run. JIT is fastest; the interpreters are slower but more accurate.";
      order = 13;
    };

    fastMemory = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Fast memory";
      description = "A speed-up that is safe for nearly every game. Turn off only if a game crashes.";
      order = 14;
    };

    soundEnable = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Sound";
      description = "Play game audio.";
      order = 15;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.ppsspp = {
      title = "PSP (PPSSPP)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = ppssppOptions.${name}; })
      ) menuSettings;
    };

    home-manager.users."${user}".home.activation.emulationPpssppSettings = ''
      export PATH="${
        lib.makeBinPath [
          pkgs.crudini
          pkgs.lua5_3
          pkgs.coreutils
        ]
      }:$PATH"
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation-settings.lua} ${spec}
    '';
  };
}
