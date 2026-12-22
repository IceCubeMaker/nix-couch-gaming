# modules/emulation/cemu-graphicpacks.nix
#
# Cemu's community graphic packs, installed declaratively and switched on for
# Breath of the Wild (and a resolution pack for several other games) from
# the Setup Manager (gaming / "Cemu graphics").
#
# There is no ray tracing here and there is none to be had: BOTW is a Wii U
# title, Cemu translates its GX2 shaders and has no RT path, and the
# "BOTW with ray tracing" videos are ReShade RTGI -- a paid third-party
# shader injected into the D3D/OpenGL swapchain, which is not something this
# config can install for you and does not work reliably against Cemu on
# Linux anyway. What *is* real, and is what this module enables: rendering
# the game far above native and downsampling, better anti-aliasing, much
# higher-resolution shadows over a longer distance, longer draw distance,
# and lifting the 30fps cap.
#
# The packs come from cemu-project/cemu_graphic_packs, the collection Cemu's
# own updater downloads, pinned to a release rather than fetched at runtime.
# Cemu finds them through ~/.local/share/Cemu/graphicPacks and identifies
# each by the path of its rules.txt relative to that data directory -- which
# is what lua/emulation/cemu-graphicpacks.lua writes into settings.xml.
# That folder must be a real copy: Cemu computes the relative path with
# fs::relative, which resolves symlinks, so a link into the store turned every
# key into ../../nix/store/... and no pack ever matched its settings entry.
#
# Hardware-specific choices are detected, never declared in a setup: the
# NVIDIA-only anti-aliasing preset and the two NVIDIA driver workarounds are
# gated on machine/gpu.nix's hasNvidia, and the AMD/Intel shadow fix on its
# absence. Moving this config to a different box picks the right ones by
# itself.
#
# Options: gaming.emulation.cemu.graphics.*  — gaming.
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
  gcfg = cfg.cemu.graphics;
  user = config.gaming.user;

  running = cfg.platforms.wiiu.enable;

  hasNvidia = lib.elem "nvidia" config.services.xserver.videoDrivers;

  packs = pkgs.fetchzip {
    name = "cemu-graphic-packs-981";
    url = "https://github.com/cemu-project/cemu_graphic_packs/releases/download/Github981/graphicPacks981.zip";
    hash = "sha256-8yHOTfgCSMgicD+jzRoSX78IqEcaf0IPk3FsDVinkxQ=";
    # The zip is a flat set of per-game folders, no wrapping directory.
    stripRoot = false;
  };

  dataDir = "/home/${user}/.local/share/Cemu";

  # Preset names are the strings in the pack's own rules.txt, verbatim --
  # Cemu matches them literally, so "High (200%)" cannot be tidied up here.
  resolutions = [
    "1280x720 (HD, Default)"
    "1600x900 (HD+)"
    "1920x1080 (Full HD)"
    "2560x1440 (2K)"
    "3200x1800"
    "3840x2160 (4K)"
    "5120x2880 (5K)"
  ];
  shadowLevels = [
    "Low (50%)"
    "Medium (100%, Default)"
    "High (200%)"
    "Ultra (300%)"
    "Extreme (400%, Unstable)"
  ];
  shadowDistances = [
    "Medium (Lower Draw Distance, Sharper Shadows)"
    "High (Default)"
    "Very High (Recommended)"
  ];
  fpsLimits = [
    "30FPS Limit"
    "60FPS Limit (Default)"
    "72FPS Limit"
    "75FPS Limit"
    "90FPS Limit"
    "120FPS Limit"
    "144FPS Limit"
  ];
  drawDistances = [
    "Medium (1x)"
    "High (1.25x)"
    "Ultra (1.5x)"
  ];
  # The Enhancements pack's colour grading presets (once a separate "Clarity"
  # pack, a ReShade-style look built into the game's own shaders).
  clarityPresets = [
    "Serfrost's Preset (Recommended)"
    "Serfrost's Preset (Dim Display)"
    "Serfrost's Preset (Bright Display)"
    "Bruz's Preset"
    "CellHunter's Preset"
    "Jamie's Preset"
    "t3nka Neutral+"
    "The Complaining Gamer's Preset"
    "ViskClarity Preset"
    "Contrasty Preset"
    "Filmic Preset"
    "Silentverge's Survival of the Wild Preset (Warmer)"
    "Silentverge's Survival of the Wild Preset (Colder)"
    "Godot's Mexican Preset"
    "Hexaae's Clear Preset"
    "MaranBr Preset (Little More Intense)"
    "YeMaoWuXin's Preset (Bright colors)"
    "YeMaoWuXin's Preset (Vivid and clear)"
    "Cobalt's Preset (Saturated & Bright)"
  ];

  drawDistanceCategories = [
    "NPC, Enemies And Other Entities"
    "Terrain, Buildings, Bushes And Other Objects"
    "Trees (2D Billboards)"
    "Grass Blades Density"
    "Texture Distance Detail (LOD)"
  ];

  # FXAA has an NVIDIA-tuned variant in the pack; on anything else the
  # generic one is the correct choice, not a worse one.
  aaPreset =
    aa: if aa == "auto" then (if hasNvidia then "NVIDIA FXAA" else "Normal FXAA (Default)") else aa;

  line = parts: lib.concatStringsSep "\t" parts;
  # Three fields, like a preset line, so menu tags (menu-setting.nix) start
  # at the same column on both.
  packLine =
    path:
    line [
      "pack"
      "graphicPacks/${path}/rules.txt"
      ""
    ];
  # Stands in for a menu value that turns its packs off, so the applier
  # still knows the value exists.
  noPacks = line [
    "none"
    ""
    ""
  ];
  presetLine =
    category: preset:
    line [
      "preset"
      category
      preset
    ];

  # Settings the player may change from a menu (menu-setting.nix): the value
  # here is the default. The driver workarounds below stay fixed.
  ms = import ./menu-setting.nix { inherit lib; };
  graphicsOptions = options.gaming.emulation.cemu.graphics;
  menuSetting = ms.of { prefix = "cemu-graphics"; current = gcfg; options = graphicsOptions; };
  menuLines = name: lines: ms.lines (menuSetting name // { inherit lines; });
  menuNames = [
    "resolution"
    "antiAliasing"
    "shadows"
    "shadowDrawDistance"
    "fpsLimit"
    "drawDistance"
    "clarity"
    "otherResolution"
  ];

  botwGraphics = [
    (packLine "BreathOfTheWild/Graphics")
  ]
  ++ menuLines "resolution" (v: [ (presetLine "Resolution" v) ])
  ++ menuLines "antiAliasing" (v: [ (presetLine "Anti-Aliasing" (aaPreset v)) ])
  ++ menuLines "shadows" (v: [ (presetLine "Shadows" v) ])
  ++ menuLines "shadowDrawDistance" (v: [ (presetLine "Shadow Draw Distance" v) ]);

  botwFps = menuLines "fpsLimit" (
    v:
    if v == "off" then
      [ noPacks ]
    else
      [
        (packLine "BreathOfTheWild/Mods/FPS++")
        (presetLine "FPS Limit" v)
      ]
  );

  botwDrawDistance = menuLines "drawDistance" (
    v:
    if v == "off" then
      [ noPacks ]
    else
      [ (packLine "BreathOfTheWild/Mods/DrawDistance") ] ++ map (c: presetLine c v) drawDistanceCategories
  );

  # The Enhancements pack also carries the texture filtering, so turning it on
  # sets that to the pack's best (16x costs nothing on a desktop GPU).
  botwClarity = menuLines "clarity" (
    v:
    if v == "off" then
      [ noPacks ]
    else
      [
        (packLine "BreathOfTheWild/Enhancements")
        (presetLine "Clarity" v)
        (presetLine "Anisotropic Filtering" "Extreme (16x)")
      ]
  );

  # Driver-specific rendering bugs, not preferences: the NVIDIA pair fixes
  # stretched clouds and broken explosion smoke on NVIDIA's GL/Vulkan
  # drivers, and AmdIntelShadows fixes shadow artefacts everywhere else.
  botwWorkarounds =
    if hasNvidia then
      [
        (packLine "BreathOfTheWild/Workarounds/NVIDIAStretchedClouds")
        (packLine "BreathOfTheWild/Workarounds/NVIDIAExplosionSmoke")
      ]
    else
      [
        (packLine "BreathOfTheWild/!Override/AmdIntelShadows")
      ];

  # Resolution packs for the other games, keyed by the size picked in
  # otherResolution. Each pack names its presets its own way (and Mario Kart
  # 8 keeps a separate GamePad resolution, left alone), hence the table.
  plain = {
    "1080p" = "1920x1080";
    "1440p" = "2560x1440";
    "4K" = "3840x2160";
  };
  otherGames = [
    {
      pack = "Bayonetta2/Graphics";
      category = "Resolution";
      presets = plain;
    }
    {
      pack = "MarioKart8/Graphics";
      category = "TV Resolution";
      presets = {
        "1080p" = "1920x1080 (Full HD)";
        "1440p" = "2560x1440 (2K)";
        "4K" = "3840x2160 (4K)";
      };
    }
    {
      pack = "WindWakerHD_Resolution";
      category = "";
      presets = plain // {
        "1080p" = "1920x1080 (Default)";
      };
    }
    {
      pack = "Pikmin3_Resolution";
      category = "";
      presets = plain;
    }
    {
      pack = "PokkenTournament_Resolution";
      category = "";
      presets = plain;
    }
    {
      pack = "ColorSplash_Resolution";
      category = "";
      presets = plain;
    }
  ];
  otherPacks = menuLines "otherResolution" (
    v:
    if v == "native" then
      [ noPacks ]
    else
      lib.concatMap (g: [
        (packLine g.pack)
        (presetLine g.category g.presets.${v})
      ]) otherGames
  );

  spec = pkgs.writeText "cemu-graphicpacks.spec" (
    lib.concatStringsSep "\n" (
      botwGraphics ++ botwFps ++ botwDrawDistance ++ botwClarity ++ botwWorkarounds ++ otherPacks
    )
    + "\n"
  );

  req = {
    op = "and";
    args = [
      {
        op = "truthy";
        path = "gaming.emulation.platforms.wiiu.enable";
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

  mk =
    {
      type,
      default,
      label,
      description,
      order,
      choices,
    }:
    mkOption { inherit type default description; }
    // {
      inherit label;
      meta = {
        kind = "enum";
        category = "gaming";
        subcategory = "Cemu graphics";
        inherit order choices;
        requires = req;
      };
    };
in
{
  options.gaming.emulation.cemu.graphics = {
    resolution = mk {
      type = types.enum resolutions;
      choices = resolutions;
      default = "2560x1440 (2K)";
      label = "Breath of the Wild: resolution";
      description = "What the game renders at internally, before it is scaled to the screen. Rendering above the display's own resolution is what removes the shimmer on grass and distant rocks. 2K is a comfortable target for a mid-range GPU; 4K and 5K look better still and cost a lot more.";
      order = 1;
    };

    antiAliasing = mk {
      type = types.enum [
        "auto"
        "None"
        "Normal FXAA (Default)"
        "NVIDIA FXAA"
      ];
      choices = [
        "auto"
        "None"
        "Normal FXAA (Default)"
        "NVIDIA FXAA"
      ];
      default = "auto";
      label = "Breath of the Wild: anti-aliasing";
      description = "Edge smoothing. \"auto\" picks the NVIDIA-tuned FXAA on an NVIDIA GPU and the generic one everywhere else, which is what you want unless you are comparing them by eye.";
      order = 2;
    };

    shadows = mk {
      type = types.enum shadowLevels;
      choices = shadowLevels;
      default = "High (200%)";
      label = "Breath of the Wild: shadow quality";
      description = "Shadow map resolution. The single most visible upgrade after resolution -- vanilla shadows are blocky up close. Extreme is marked unstable by the pack's own authors.";
      order = 3;
    };

    shadowDrawDistance = mk {
      type = types.enum shadowDistances;
      choices = shadowDistances;
      default = "Very High (Recommended)";
      label = "Breath of the Wild: shadow distance";
      description = "How far from Link shadows keep being drawn. Low settings make shadows pop in a few metres ahead.";
      order = 4;
    };

    drawDistance = mk {
      type = types.enum ([ "off" ] ++ drawDistances);
      choices = [ "off" ] ++ drawDistances;
      default = "High (1.25x)";
      label = "Breath of the Wild: draw distance";
      description = "How far away grass, trees, buildings and enemies keep their detailed form. Applied to every category the pack offers. Beyond Ultra the pack needs its Extended Memory companion, so this stops there.";
      order = 5;
    };

    clarity = mk {
      type = types.enum ([ "off" ] ++ clarityPresets);
      choices = [ "off" ] ++ clarityPresets;
      default = "off";
      label = "Breath of the Wild: colour preset (Clarity)";
      description = "Colour grading, contrast and sharpening from the Enhancements pack: the community's ReShade-style looks, run inside the game's own shaders. Serfrost's Recommended is the usual pick. Also sets texture filtering to 16x.";
      order = 7;
    };

    fpsLimit = mk {
      type = types.enum ([ "off" ] ++ fpsLimits);
      choices = [ "off" ] ++ fpsLimits;
      default = "60FPS Limit (Default)";
      label = "Breath of the Wild: frame rate";
      description = "FPS++ lifts the game's 30fps cap. 60 is the safe choice; the game's physics start misbehaving well above that. \"off\" leaves the cap alone.";
      order = 6;
    };

    otherResolution = mk {
      type = types.enum [
        "native"
        "1080p"
        "1440p"
        "4K"
      ];
      choices = [
        "native"
        "1080p"
        "1440p"
        "4K"
      ];
      default = "native";
      label = "Other games: resolution";
      description = "Render resolution for the Wii U games with a resolution pack besides Breath of the Wild: Bayonetta 2, Mario Kart 8, The Wind Waker HD, Pikmin 3, Pokkén Tournament and Paper Mario: Color Splash. Most run at 720p natively; 4K is easy for a mid-range GPU in these.";
      order = 8;
    };
  };

  config = lib.mkIf running {
    systemd.tmpfiles.rules = [
      "d ${dataDir} 0755 ${user} users -"
    ];

    gaming.emulation.menus.cemu-graphics = {
      title = "Wii U graphic packs (Cemu)";
      inherit spec;
      applier = ../../lua/emulation/cemu-graphicpacks.lua;
      settings = map (
        name: ms.entry (menuSetting name // { option = graphicsOptions.${name}; })
      ) menuNames;
    };

    # A real copy of the packs (see the top of this file), replaced only when
    # the pinned release changes; .source records which one it is.
    gaming.home.activation.cemuGraphicPacks = ''
      gp=${lib.escapeShellArg "${dataDir}/graphicPacks"}
      if [ -L "$gp" ] || [ "$(cat "$gp/.source" 2>/dev/null)" != ${packs} ]; then
        rm -rf "$gp.new"
        ${pkgs.coreutils}/bin/cp -rL --no-preserve=mode,ownership ${packs} "$gp.new"
        echo ${packs} > "$gp.new/.source"
        rm -rf "$gp"
        mv "$gp.new" "$gp"
      fi
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation/cemu-graphicpacks.lua} ${spec} \
        ${lib.escapeShellArg "/home/${user}/.config/Cemu/settings.xml"}
    '';
  };
}
