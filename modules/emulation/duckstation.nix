# modules/emulation/duckstation.nix
# DuckStation's own settings, exposed to the Setup Manager and merged into
# ~/.config/duckstation/settings.ini on every rebuild. Controller profiles and
# per-game files are separate and never touched.
# Options: gaming.emulation.duckstation.settings.*  — gaming.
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
  ds = cfg.duckstation.settings;

  # Only relevant when the PlayStation platform is on and DuckStation is its
  # chosen emulator (the platform can also use a RetroArch core or Mednafen).
  running = cfg.platforms.ps1.enable && cfg.platforms.ps1.emulator == "DuckStation";
  # The bundle check is needed here too -- see gaming/emulation/cemu.nix's req.
  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.ps1.enable";
      }
      {
        op = "eq";
        path = "gaming.emulation.platforms.ps1.emulator";
        value = "DuckStation";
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
    subcategory = "Emulation/Sony/PlayStation/DuckStation Settings";
    requires = req;
  };

  # Nested under the PlayStation platform itself (ps1 has three
  # emulator choices -- SwanStation, DuckStation, Mednafen -- so
  # "DuckStation Settings" names which one these are for, rather than
  # a bare "Settings" that could be mistaken for the platform's own).
  # See gaming/emulation/cemu.nix's subcategory comment for why it's nested
  # here at all.

  ini = target: raw: "ini\t${home}/.config/duckstation/settings.ini\t${target}\t${raw}\t";
  b = v: if v then "true" else "false";
  pick = map: label: toString map.${label};

  msaa = {
    "Off" = 1;
    "2x" = 2;
    "4x" = 4;
    "8x" = 8;
  };

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: renderer, full screen, audio and CPU modes are what keeps DuckStation working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  duckstationOptions = options.gaming.emulation.duckstation.settings;
  menuSettings = {
    resolutionScale = v: [ (ini "GPU::ResolutionScale" (toString v)) ];
    msaa = v: [ (ini "GPU::Multisamples" (pick msaa v)) ];
    pgxp = v: [ (ini "GPU::PGXPEnable" (b v)) ];
    textureFilter = v: [ (ini "GPU::TextureFilter" v) ];
    vsync = v: [ (ini "Display::VSync" (b v)) ];
    aspectRatio = v: [ (ini "Display::AspectRatio" v) ];
    rewind = v: [ (ini "Main::RewindEnable" (b v)) ];
  };
  # Menu values for settings whose type doesn't list them.
  menuValues = {
    resolutionScale = [
      1
      2
      3
      4
      5
      6
      8
    ];
  };
  menuSetting = name: {
    id = "duckstation.${name}";
    current = ds.${name};
    values = menuValues.${name} or (ms.valuesOfOption duckstationOptions.${name});
  };

  spec = pkgs.writeText "duckstation-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (ini "GPU::Renderer" ds.renderer)
        (ini "Main::StartFullscreen" (b ds.startFullscreen))
        (ini "Audio::Backend" ds.audioBackend)
        (ini "CPU::ExecutionMode" ds.executionMode)
        (ini "CPU::FastmemMode" ds.fastmemMode)
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.duckstation.settings = {
    renderer = mk {
      kind = "enum";
      type = types.enum [
        "Automatic"
        "Vulkan"
        "OpenGL"
        "Software"
      ];
      choices = [
        "Automatic"
        "Vulkan"
        "OpenGL"
        "Software"
      ];
      default = "Automatic";
      label = "Graphics backend";
      description = "How DuckStation draws the picture. Automatic picks Vulkan on most systems.";
      order = 1;
    };

    resolutionScale = mk {
      kind = "int";
      type = types.int;
      default = 1;
      label = "Internal resolution";
      description = "Render scale. 1 is native; higher numbers look sharper and need a stronger GPU.";
      order = 2;
    };

    msaa = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames msaa);
      choices = builtins.attrNames msaa;
      default = "Off";
      label = "Anti-aliasing";
      description = "Smooth jagged polygon edges. Off is fastest; 2x-8x cost more.";
      order = 3;
    };

    pgxp = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Geometry correction (PGXP)";
      description = "Fix the wobbling textures and jittering geometry common on the original PlayStation.";
      order = 4;
    };

    textureFilter = mk {
      kind = "enum";
      type = types.enum [
        "Nearest"
        "Bilinear"
      ];
      choices = [
        "Nearest"
        "Bilinear"
      ];
      default = "Nearest";
      label = "Texture filtering";
      description = "Nearest keeps the sharp, blocky look of the original; Bilinear smooths it.";
      order = 5;
    };

    vsync = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "VSync";
      description = "Sync drawing to the monitor to stop screen tearing.";
      order = 6;
    };

    aspectRatio = mk {
      kind = "enum";
      type = types.enum [
        "Auto (Game Native)"
        "Stretch To Fill"
        "4:3"
        "16:9"
        "21:9"
      ];
      choices = [
        "Auto (Game Native)"
        "Stretch To Fill"
        "4:3"
        "16:9"
        "21:9"
      ];
      default = "Auto (Game Native)";
      label = "Aspect ratio";
      description = "The shape of the picture. Auto follows the game; the rest force a fixed shape.";
      order = 7;
    };

    startFullscreen = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Start full screen";
      description = "Open games full screen instead of in a window.";
      order = 8;
    };

    rewind = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Rewind";
      description = "Allow rewinding gameplay at any moment. Uses extra memory.";
      order = 9;
    };

    audioBackend = mk {
      kind = "enum";
      type = types.enum [
        "Cubeb"
        "SDL"
        "Null"
      ];
      choices = [
        "Cubeb"
        "SDL"
        "Null"
      ];
      default = "Cubeb";
      label = "Audio backend";
      description = "How DuckStation sends sound to the system. Cubeb is the safe default.";
      order = 10;
    };

    executionMode = mk {
      kind = "enum";
      type = types.enum [
        "Recompiler"
        "CachedInterpreter"
        "Interpreter"
      ];
      choices = [
        "Recompiler"
        "CachedInterpreter"
        "Interpreter"
      ];
      default = "Recompiler";
      label = "CPU mode";
      description = "How the PlayStation CPU is run. Recompiler is fastest; the interpreters are slower but more accurate.";
      order = 11;
    };

    fastmemMode = mk {
      kind = "enum";
      type = types.enum [
        "MMap"
        "LUT"
        "Disabled"
      ];
      choices = [
        "MMap"
        "LUT"
        "Disabled"
      ];
      default = "MMap";
      label = "Fast memory";
      description = "Speed up memory access. Leave on; Disabled is only a troubleshooting fallback.";
      order = 12;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.duckstation = {
      title = "PlayStation (DuckStation)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = duckstationOptions.${name}; })
      ) menuSettings;
    };

    home-manager.users."${user}".home.activation.emulationDuckstationSettings = ''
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
