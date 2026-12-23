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
  # What the menu shows: the preset names above are the pack's own strings
  # (they must stay verbatim, see `resolutions`), so tidy them for reading
  # only. The pack's "Default" tags are dropped and "(default)" marks the
  # value set here instead, which is what the menu calls the default
  # ("Changed from default"); "60FPS Limit" reads "60 FPS".
  # "60FPS Limit (Default)" -> "60 FPS (default)", "1280x720 (HD, Default)"
  # -> "1280x720 (HD)", "Very High (Recommended)" -> "Very High (recommended,
  # default)" when it is the value set here.
  tidyLabel =
    current: v:
    let
      base = builtins.replaceStrings
        [
          " (Default)"
          ", Default)"
          "(Recommended)"
          ", Unstable)"
          "(Lower Draw Distance, Sharper Shadows)"
          "FPS Limit"
        ]
        [
          ""
          ")"
          "(recommended)"
          ", unstable)"
          "(lower draw distance, sharper shadows)"
          " FPS"
        ]
        (ms.defaultLabel v);
      n = builtins.stringLength base;
    in
    if v != current then
      base
    else if n > 0 && builtins.substring (n - 1) 1 base == ")" then
      "${builtins.substring 0 (n - 1) base}, default)"
    else
      "${base} (default)";
  menuSetting = ms.of {
    prefix = "cemu-graphics";
    current = gcfg;
    options = graphicsOptions;
    menuLabels = lib.genAttrs menuNames (name: tidyLabel gcfg.${name});
  };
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
      description = "Render size. Above the screen's own removes shimmer; 4K and 5K cost a lot.";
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
      description = "Smooth jagged edges. Auto picks the best kind for your graphics card.";
      order = 2;
    };

    shadows = mk {
      type = types.enum shadowLevels;
      choices = shadowLevels;
      default = "High (200%)";
      label = "Breath of the Wild: shadow quality";
      description = "Sharper shadows up close. Extreme can be unstable.";
      order = 3;
    };

    shadowDrawDistance = mk {
      type = types.enum shadowDistances;
      choices = shadowDistances;
      default = "Very High (Recommended)";
      label = "Breath of the Wild: shadow distance";
      description = "How far away shadows are drawn. Lower makes them pop in.";
      order = 4;
    };

    drawDistance = mk {
      type = types.enum ([ "off" ] ++ drawDistances);
      choices = [ "off" ] ++ drawDistances;
      default = "High (1.25x)";
      label = "Breath of the Wild: draw distance";
      description = "How far away grass, trees and buildings stay detailed.";
      order = 5;
    };

    clarity = mk {
      type = types.enum ([ "off" ] ++ clarityPresets);
      choices = [ "off" ] ++ clarityPresets;
      default = "off";
      label = "Breath of the Wild: colour preset (Clarity)";
      description = "Colour and contrast looks made by the community. Serfrost's is the usual pick.";
      order = 7;
    };

    fpsLimit = mk {
      type = types.enum ([ "off" ] ++ fpsLimits);
      choices = [ "off" ] ++ fpsLimits;
      default = "60FPS Limit (Default)";
      label = "Breath of the Wild: frame rate";
      description = "60 is the safe choice; much higher can break the game's physics. Off keeps 30.";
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
      description = "Render size for Mario Kart 8, Wind Waker HD, Pikmin 3 and other packs.";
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
    # the pinned release changes; .source records which one it is. Cemu scans
    # graphicPacks/ recursively, so the pinned packs share it with the user's
    # own packs and Cemu's downloadedGraphicPacks/: only the top-level folders
    # the pin installed (listed in .pinned-packs) are replaced, never the rest.
    gaming.home.activation.cemuGraphicPacks = ''
      gp=${lib.escapeShellArg "${dataDir}/graphicPacks"}
      # An old setup linked the folder into the store; the link holds no data.
      if [ -L "$gp" ]; then rm -f "$gp"; fi
      mkdir -p "$gp"
      oldsrc="$(cat "$gp/.source" 2>/dev/null || true)"
      if [ "$oldsrc" != ${packs} ]; then
        # Folders the previous pin installed: its manifest, else (installs
        # from before the manifest existed) the previous release's own
        # listing, else the new release's names.
        if [ -f "$gp/.pinned-packs" ]; then
          old="$(cat "$gp/.pinned-packs")"
        elif [ -n "$oldsrc" ] && [ -d "$oldsrc" ]; then
          old="$(ls -A "$oldsrc")"
        else
          old="$(ls -A ${packs})"
        fi
        printf '%s\n' "$old" | while IFS= read -r name; do
          case "$name" in ""|.|..|*/*|downloadedGraphicPacks|.source|.pinned-packs) continue ;; esac
          rm -rf "$gp/$name"
        done
        for src in ${packs}/* ${packs}/.[!.]*; do
          [ -e "$src" ] || continue
          name="''${src##*/}"
          rm -rf "$gp/$name"
          ${pkgs.coreutils}/bin/cp -rL --no-preserve=mode,ownership "$src" "$gp/$name"
        done
        ls -A ${packs} > "$gp/.pinned-packs"
        # Written last: an interrupted copy is redone on the next activation.
        echo ${packs} > "$gp/.source"
      fi
      ${pkgs.lua5_3}/bin/lua ${../../lua/emulation/cemu-graphicpacks.lua} ${spec} \
        ${lib.escapeShellArg "/home/${user}/.config/Cemu/settings.xml"}
    '';
  };
}
