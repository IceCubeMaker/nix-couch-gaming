# modules/emulation/rpcs3.nix
# RPCS3's own settings, exposed to the Setup Manager and merged into
# ~/.config/rpcs3/config.yml on every rebuild. Controller configs, the game
# list and per-game profiles are separate and never touched.
# Options: gaming.emulation.rpcs3.settings.*  — gaming.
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
  rp = cfg.rpcs3.settings;

  running = cfg.platforms.ps3.enable;
  # Not just ps3.enable: see gaming/emulation/cemu.nix's req for why the bundle
  # needs to be checked too, not just the platform's own stale enable value.
  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.ps3.enable";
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
    subcategory = "Emulation/Sony/PlayStation 3/Settings";
    requires = req;
  };

  # Nested under the PlayStation 3 platform itself -- see
  # gaming/emulation/cemu.nix's subcategory comment for why.

  # JSON is valid YAML, so every value can be written as its JSON literal.
  y = target: value: "yaml\t${home}/.config/rpcs3/config.yml\t${target}\t\t${builtins.toJSON value}";

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: renderer, audio, full screen and the PPU/SPU settings are what keeps RPCS3 working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  rpcs3Options = options.gaming.emulation.rpcs3.settings;
  menuSettings = {
    resolution = v: [ (y ".Video.Resolution" v) ];
    resolutionScale = v: [ (y ".Video[\"Resolution Scale\"]" v) ];
    aspectRatio = v: [ (y ".Video[\"Aspect ratio\"]" v) ];
    vsync = v: [ (y ".Video[\"VSync Mode\"]" v) ];
    frameLimit = v: [ (y ".Video[\"Frame limit\"]" v) ];
    msaa = v: [ (y ".Video.MSAA" v) ];
    outputScaling = v: [ (y ".Video[\"Output Scaling Mode\"]" v) ];
  };
  # Menu values for settings whose type doesn't list them.
  menuValues = {
    resolutionScale = [
      50
      75
      100
      150
      200
      300
    ];
  };
  menuSetting = name: {
    id = "rpcs3.${name}";
    current = rp.${name};
    values = menuValues.${name} or (ms.valuesOfOption rpcs3Options.${name});
  };

  spec = pkgs.writeText "rpcs3-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (y ".Video.Renderer" rp.renderer)
        (y ".Audio.Renderer" rp.audioRenderer)
        (y ".Miscellaneous[\"Start games in fullscreen mode\"]" rp.fullscreen)
        (y ".Core[\"PPU Decoder\"]" rp.ppuDecoder)
        (y ".Core[\"SPU Decoder\"]" rp.spuDecoder)
        (y ".Core[\"SPU Block Size\"]" rp.spuBlockSize)
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.rpcs3.settings = {
    renderer = mk {
      kind = "enum";
      type = types.enum [
        "Vulkan"
        "OpenGL"
        "Null"
      ];
      choices = [
        "Vulkan"
        "OpenGL"
        "Null"
      ];
      default = "Vulkan";
      label = "Graphics backend";
      description = "How RPCS3 draws the picture. Vulkan is fastest on most systems; OpenGL is the fallback.";
      order = 1;
    };

    resolution = mk {
      kind = "enum";
      type = types.enum [
        "1280x720"
        "1920x1080"
        "720x480"
        "720x576"
        "1600x1080"
        "1440x1080"
      ];
      choices = [
        "1280x720"
        "1920x1080"
        "720x480"
        "720x576"
        "1600x1080"
        "1440x1080"
      ];
      default = "1280x720";
      label = "Resolution";
      description = "The output size. Higher is sharper and heavier; 1280x720 is the safe default.";
      order = 2;
    };

    resolutionScale = mk {
      kind = "int";
      type = types.int;
      default = 100;
      label = "Resolution scale (%)";
      description = "Extra internal resolution on top of the output size. 100 is native.";
      order = 3;
    };

    aspectRatio = mk {
      kind = "enum";
      type = types.enum [
        "16:9"
        "4:3"
      ];
      choices = [
        "16:9"
        "4:3"
      ];
      default = "16:9";
      label = "Aspect ratio";
      description = "The shape of the picture. 16:9 is widescreen; 4:3 matches older displays.";
      order = 4;
    };

    vsync = mk {
      kind = "enum";
      type = types.enum [
        "Disabled"
        "Adaptive"
        "Full"
      ];
      choices = [
        "Disabled"
        "Adaptive"
        "Full"
      ];
      default = "Disabled";
      label = "VSync mode";
      description = "How drawing syncs to the monitor. Disabled is lowest latency; Full removes tearing.";
      order = 5;
    };

    frameLimit = mk {
      kind = "enum";
      type = types.enum [
        "Auto"
        "Off"
        "30"
        "60"
        "120"
        "Display"
        "PS3 Native"
      ];
      choices = [
        "Auto"
        "Off"
        "30"
        "60"
        "120"
        "Display"
        "PS3 Native"
      ];
      default = "Auto";
      label = "Frame limit";
      description = "Cap the frame rate. Auto matches the game; Off runs as fast as the CPU allows.";
      order = 6;
    };

    msaa = mk {
      kind = "enum";
      type = types.enum [
        "Auto"
        "Disabled"
      ];
      choices = [
        "Auto"
        "Disabled"
      ];
      default = "Auto";
      label = "Anti-aliasing";
      description = "Smooth jagged edges. Auto lets the game decide; Disabled is fastest.";
      order = 7;
    };

    outputScaling = mk {
      kind = "enum";
      type = types.enum [
        "Bilinear"
        "Nearest"
        "FidelityFX Super Resolution"
      ];
      choices = [
        "Bilinear"
        "Nearest"
        "FidelityFX Super Resolution"
      ];
      default = "Bilinear";
      label = "Output scaling";
      description = "How the picture is scaled to the window. Bilinear is smooth; Nearest is sharp.";
      order = 8;
    };

    audioRenderer = mk {
      kind = "enum";
      type = types.enum [
        "Cubeb"
        "FAudio"
        "Null"
      ];
      choices = [
        "Cubeb"
        "FAudio"
        "Null"
      ];
      default = "Cubeb";
      label = "Audio backend";
      description = "How RPCS3 sends sound to the system. Cubeb is the safe default.";
      order = 9;
    };

    fullscreen = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Start full screen";
      description = "Open games full screen instead of in a window.";
      order = 10;
    };

    ppuDecoder = mk {
      kind = "enum";
      type = types.enum [
        "Recompiler (LLVM)"
        "Interpreter (static)"
      ];
      choices = [
        "Recompiler (LLVM)"
        "Interpreter (static)"
      ];
      default = "Recompiler (LLVM)";
      label = "PPU decoder";
      description = "How the main CPU is run. The recompiler is much faster; the interpreter is for troubleshooting.";
      order = 11;
    };

    spuDecoder = mk {
      kind = "enum";
      type = types.enum [
        "Recompiler (LLVM)"
        "Recompiler (ASMJIT)"
        "Interpreter (dynamic)"
        "Interpreter (static)"
      ];
      choices = [
        "Recompiler (LLVM)"
        "Recompiler (ASMJIT)"
        "Interpreter (dynamic)"
        "Interpreter (static)"
      ];
      default = "Recompiler (LLVM)";
      label = "SPU decoder";
      description = "How the audio processor is run. The recompiler is fastest; interpreters are fallbacks.";
      order = 12;
    };

    spuBlockSize = mk {
      kind = "enum";
      type = types.enum [
        "Safe"
        "Mega"
        "Giga"
      ];
      choices = [
        "Safe"
        "Mega"
        "Giga"
      ];
      default = "Safe";
      label = "SPU block size";
      description = "Larger blocks are faster but can break audio in a few games. Safe is the default.";
      order = 13;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.rpcs3 = {
      title = "PlayStation 3 (RPCS3)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = rpcs3Options.${name}; })
      ) menuSettings;
    };

    home-manager.users."${user}".home.activation.emulationRpcs3Settings = ''
      export PATH="${
        lib.makeBinPath [
          pkgs.yq-go
          pkgs.lua5_3
          pkgs.coreutils
        ]
      }:$PATH"
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation-settings.lua} ${spec}
    '';
  };
}
