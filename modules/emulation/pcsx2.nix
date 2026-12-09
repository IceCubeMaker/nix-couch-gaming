# modules/emulation/pcsx2.nix
# PCSX2's own settings, exposed to the Setup Manager and merged into
# ~/.config/PCSX2/inis/PCSX2.ini on every rebuild. Only the keys named here are
# touched -- memory cards, controller bindings and BIOS paths are left alone.
# Options: gaming.emulation.pcsx2.settings.*  — gaming.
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
  ps = cfg.pcsx2.settings;

  running = cfg.platforms.ps2.enable;
  # Not just ps2.enable: see gaming/emulation/cemu.nix's req for why the bundle
  # needs to be checked too, not just the platform's own stale enable value.
  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.ps2.enable";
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
    subcategory = "Emulation/Sony/PlayStation 2/Settings";
    requires = req;
  };

  # Nested under the PlayStation 2 platform itself -- see
  # gaming/emulation/cemu.nix's subcategory comment for why.

  ini = target: raw: "ini\t${home}/.config/PCSX2/inis/PCSX2.ini\t${target}\t${raw}\t";
  b = v: if v then "true" else "false";
  pick = map: label: toString map.${label};

  renderers = {
    "Auto" = -1;
    "OpenGL" = 12;
    "Software" = 13;
    "Vulkan" = 14;
  };
  upscales = {
    "1x" = 1;
    "2x" = 2;
    "3x" = 3;
    "4x" = 4;
    "5x" = 5;
    "6x" = 6;
    "7x" = 7;
    "8x" = 8;
  };
  filters = {
    "Nearest" = 0;
    "Forced" = 1;
    "PS2 default" = 2;
    "Forced (no sprites)" = 3;
  };
  blends = {
    "Minimum" = 0;
    "Basic" = 1;
    "Medium" = 2;
    "High" = 3;
    "Full" = 4;
    "Maximum" = 5;
  };

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The rest of the spec is fixed: renderer, CPU recompilers, audio and full screen are what keeps PCSX2 working on the TV.
  ms = import ./menu-setting.nix { inherit lib; };
  pcsx2Options = options.gaming.emulation.pcsx2.settings;
  menuSettings = {
    upscale = v: [ (ini "EmuCore/GS::upscale_multiplier" (pick upscales v)) ];
    vsync = v: [ (ini "EmuCore/GS::VsyncEnable" (b v)) ];
    frameLimit = v: [ (ini "EmuCore/GS::FrameLimitEnable" (b v)) ];
    aspectRatio = v: [ (ini "EmuCore/GS::AspectRatio" v) ];
    textureFilter = v: [ (ini "EmuCore/GS::filter" (pick filters v)) ];
    blending = v: [ (ini "EmuCore/GS::accurate_blending_unit" (pick blends v)) ];
  };
  menuSetting = name: {
    id = "pcsx2.${name}";
    current = ps.${name};
    values = ms.valuesOfOption pcsx2Options.${name};
  };

  spec = pkgs.writeText "pcsx2-settings.spec" (
    lib.concatStringsSep "\n" (
      [
        (ini "EmuCore/GS::Renderer" (pick renderers ps.renderer))
        (ini "EmuCore/CPU/Recompiler::EnableEE" (b ps.eeRecompiler))
        (ini "EmuCore/CPU/Recompiler::EnableVU1" (b ps.vuRecompiler))
        (ini "EmuCore/CPU/Recompiler::EnableFastmem" (b ps.fastmem))
        (ini "EmuCore/Speedhacks::vuThread" (b ps.mtvu))
        (ini "SPU2/Output::Backend" ps.audioBackend)
        (ini "SPU2/Output::BufferMS" (toString ps.audioBuffer))
        (ini "UI::StartFullscreen" (b ps.startFullscreen))
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: lines: ms.lines (menuSetting name // { inherit lines; })) menuSettings
      )
    )
  );
in
{
  options.gaming.emulation.pcsx2.settings = {
    renderer = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames renderers);
      choices = builtins.attrNames renderers;
      default = "Auto";
      label = "Graphics backend";
      description = "How PCSX2 draws the picture. Auto picks Vulkan on most systems; OpenGL and Software are fallbacks.";
      order = 1;
    };

    upscale = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames upscales);
      choices = builtins.attrNames upscales;
      default = "1x";
      label = "Internal resolution";
      description = "Render scale. 1x is native; 2x-8x look sharper and need a stronger GPU.";
      order = 2;
    };

    vsync = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "VSync";
      description = "Sync drawing to the monitor to stop screen tearing.";
      order = 3;
    };

    frameLimit = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Frame limit";
      description = "Hold games at their intended speed. Turning this off lets them run as fast as the CPU allows.";
      order = 4;
    };

    aspectRatio = mk {
      kind = "enum";
      type = types.enum [
        "Auto 4:3/3:2"
        "4:3"
        "16:9"
        "Stretch"
      ];
      choices = [
        "Auto 4:3/3:2"
        "4:3"
        "16:9"
        "Stretch"
      ];
      default = "Auto 4:3/3:2";
      label = "Aspect ratio";
      description = "The shape of the picture. Auto follows the game; the rest force a fixed shape.";
      order = 5;
    };

    textureFilter = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames filters);
      choices = builtins.attrNames filters;
      default = "PS2 default";
      label = "Texture filtering";
      description = "How textures are smoothed when scaled up. PS2 default matches the original console.";
      order = 6;
    };

    blending = mk {
      kind = "enum";
      type = types.enum (builtins.attrNames blends);
      choices = builtins.attrNames blends;
      default = "Basic";
      label = "Blending accuracy";
      description = "Higher settings fix effects some games get wrong, at a performance cost.";
      order = 7;
    };

    eeRecompiler = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "EE recompiler";
      description = "Translate the main CPU on the fly for much better speed. Leave on unless a game misbehaves.";
      order = 8;
    };

    vuRecompiler = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "VU1 recompiler";
      description = "Translate the vector unit on the fly for much better speed. Leave on unless a game misbehaves.";
      order = 9;
    };

    fastmem = mk {
      kind = "bool";
      type = types.bool;
      default = true;
      label = "Fast memory access";
      description = "A speed-up that is safe on most systems. Turn off only if a game crashes at startup.";
      order = 10;
    };

    mtvu = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Multi-threaded VU";
      description = "Move vector work to another thread for more speed. A few games are unstable with this on.";
      order = 11;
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
      description = "How PCSX2 sends sound to the system. Cubeb is the safe default.";
      order = 12;
    };

    audioBuffer = mk {
      kind = "int";
      type = types.int;
      default = 50;
      label = "Audio buffer (ms)";
      description = "Larger values are more crackle-proof but add sound delay. 50 is a good balance.";
      order = 13;
    };

    startFullscreen = mk {
      kind = "bool";
      type = types.bool;
      default = false;
      label = "Start full screen";
      description = "Open games full screen instead of in a window.";
      order = 14;
    };
  };

  config = lib.mkIf running {
    gaming.emulation.menus.pcsx2 = {
      title = "PlayStation 2 (PCSX2)";
      inherit spec;
      settings = lib.mapAttrsToList (
        name: _: ms.entry (menuSetting name // { option = pcsx2Options.${name}; })
      ) menuSettings;
    };

    home-manager.users."${user}".home.activation.emulationPcsx2Settings = ''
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
