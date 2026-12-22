-- game-mods-catalog.lua — the games the mod manager knows about and the mods it
-- can fetch for them. Pure data: no I/O, no side effects.
--
-- The game keys here must match gaming.emulation.mods.games in
-- modules/emulation/mods.nix (that option renders them as a picker in the Setup
-- Manager). Targets and the exact archive layout are described in
-- game-mods-core.lua.
--
-- A mod entry:
--   id       stable key used on the command line
--   name     human name shown in lists
--   kind     "github-release" (latest release of a repo) | "direct-url"
--            | "gamebanana" (source = the mod's id; asset picks among its files)
--            | "github-archive" (the repo's files at `ref`, default branch)
--   target   "retroarch-hts"  -> RetroArch Mupen64Plus cache/<ROM>_HIRESTEXTURES
--            "retroarch-png"  -> RetroArch Mupen64Plus hires_texture/<ROM>/
--            "port-mods"      -> a native port's mods folder (see `dest`)
--            "rom-patch"      -> a .bps/.ips patch, applied to your own ROM
--            "dolphin-textures" -> Dolphin Load/Textures/<gameId>/
--            "ryujinx-mods"   -> Ryujinx mods/contents/<titleId>/<name>/
--   format   "zip" | "7z" | "rar" | "raw" (the download is the patch itself);
--            unset: by file name. A multipart .7z.001 pulls in its siblings.
--   source   GitHub "owner/name" for github-release, or the URL for direct-url
--   asset    Lua pattern matching the release asset (single-part mods)
--   variants map of variant -> Lua pattern (when a mod ships several sizes)
--   dest     destination folder for port-mods (supports ~)
--   romName  internal ROM name for texture targets (folder/file stem)
--   note     extra guidance printed after an install
--   all      install every asset the pattern matches (a pack split into
--            separate archives), extracted over one tree
--   path     a folder inside the download to install from (github-archive)
--   romOut   rom-patch: name for the patched copy of the game's `rom`, made
--            in its own folder so it becomes a separate tile
--
-- Only patches are downloaded for ROM hacks — never ROMs. You supply the ROM:
-- a game's `rom` (relative to the ROM folder) is the copy patched by default.

return {
  games = {
    mario64 = {
      name = "Super Mario 64",
      platform = "N64",
      romName = "SUPER MARIO 64",
      romExts = { "z64", "n64", "v64" },
      mods = {
        {
          id = "reloaded",
          name = "SM64 Reloaded (UHD texture pack)",
          kind = "github-release",
          target = "retroarch-hts",
          format = "7z",
          source = "GhostlyDark/SM64-Reloaded",
          asset = "gliden64%-hts%-hd%.7z$",
          note = "In RetroArch: Quick Menu > Options, enable 'Use High-Res textures'. Set 'Texture Hires File Storage' to True for the HTS pack.",
        },
        {
          id = "character-select",
          name = "Character Select (sm64coopdx mod)",
          kind = "github-release",
          target = "port-mods",
          format = "zip",
          source = "Squishy6094/character-select-coop",
          asset = "character%-select%-coop%.zip$",
          dest = "~/.local/share/sm64coopdx/mods",
          note = "Enable the mod from sm64coopdx's in-game mod menu after launching.",
        },
        {
          id = "reloaded-pc",
          name = "SM64 Reloaded for sm64ex (UHD texture pack)",
          kind = "github-release",
          target = "port-mods",
          format = "raw",
          source = "GhostlyDark/SM64-Reloaded-PC",
          variants = {
            hd = "pc%-hd%.zip$",
            ["4k"] = "pc%-4k%.zip$",
          },
          dest = "~/.local/share/sm64ex/res",
          note = "Needs sm64ex built with EXTERNAL_DATA=1; it mounts every zip in res/ at launch.",
        },
      },
    },

    mariokart64 = {
      name = "Mario Kart 64",
      platform = "N64",
      romName = "MARIOKART64",
      romExts = { "z64", "n64", "v64" },
      mods = {
        {
          id = "reloaded-sk",
          name = "MK64 Reloaded for SpaghettiKart (.o2r)",
          kind = "github-release",
          target = "port-mods",
          format = "raw",
          source = "GhostlyDark/MK64-Reloaded",
          variants = {
            hd = "sk%-hd%.o2r$",
            ["4k"] = "sk%-4k%.o2r$",
          },
          dest = "~/.local/share/spaghettikart/mods",
          note = "SpaghettiKart loads mods/ at launch.",
        },
      },
    },

    oot = {
      name = "The Legend of Zelda: Ocarina of Time",
      platform = "N64",
      romName = "THE LEGEND OF ZELDA",
      romExts = { "z64", "n64", "v64" },
      mods = {
        {
          id = "reloaded",
          name = "OoT Reloaded (UHD texture pack)",
          kind = "github-release",
          target = "retroarch-hts",
          format = "7z",
          source = "GhostlyDark/OoT-Reloaded",
          variants = {
            hd = "gliden64%-hts%-hd%.7z$",
            ["4k"] = "gliden64%-hts%-4k%.7z%.001$",
          },
          note = "Requires GLideN64 (Mupen64Plus-Next core). Enable 'Use High-Res textures' and 'Use High-Res Full Alpha Channel' in Quick Menu > Options.",
        },
        {
          id = "community",
          name = "OoT Community Retexture (PNG pack)",
          kind = "github-release",
          target = "retroarch-png",
          format = "7z",
          source = "IanSkelskey/oot-community-retexture",
          asset = "oot%-community%-retexture%-v%d+%.7z$",
          note = "Large pack (~900MB). Under GLideN64, set 'Texture Hires File Storage' to False to use the PNG source directly.",
        },
        {
          id = "reloaded-soh",
          name = "OoT Reloaded for Ship of Harkinian (.o2r)",
          kind = "github-release",
          target = "port-mods",
          format = "7z",
          source = "GhostlyDark/OoT-Reloaded-SoH",
          variants = {
            hd = "soh%-o2r%-hd%.7z$",
            ["4k"] = "soh%-o2r%-4k%.7z%.001$",
          },
          dest = "~/.local/share/soh/mods",
          note = "Ship of Harkinian loads mods/ at launch; 'Alternate assets' (on by default, Tab in game) toggles the pack.",
        },
      },
    },

    majora = {
      name = "The Legend of Zelda: Majora's Mask",
      platform = "N64",
      romName = "ZELDA MAJORA'S MASK",
      romExts = { "z64", "n64", "v64" },
      mods = {
        {
          id = "reloaded",
          name = "MM Reloaded (UHD texture pack)",
          kind = "github-release",
          target = "retroarch-hts",
          format = "7z",
          source = "GhostlyDark/MM-Reloaded",
          variants = {
            hd = "gliden64%-hts%-hd%.7z$",
            ["4k"] = "gliden64%-hts%-4k%.7z%.001$",
          },
          note = "Requires GLideN64 (Mupen64Plus-Next core). Enable 'Use High-Res textures' in Quick Menu > Options.",
        },
        {
          id = "reloaded-2ship",
          name = "MM Reloaded for 2 Ship 2 Harkinian (.o2r)",
          kind = "github-release",
          target = "port-mods",
          format = "7z",
          source = "GhostlyDark/MM-Reloaded-2S2H",
          variants = {
            hd = "2ship%-o2r%-hd%.7z$",
            ["4k"] = "2ship%-o2r%-4k%.7z%.001$",
          },
          dest = "~/.local/share/2ship/mods",
          note = "2Ship scans mods/ at launch. SoH/2Ship updates can add a bin/ subfolder; if the pack lands in alt/, press Escape in-game and enable 'Use Alternate Assets'.",
        },
        {
          id = "reloaded-rt64",
          name = "MM Reloaded for Zelda 64: Recompiled (.rtz)",
          kind = "github-release",
          target = "port-mods",
          format = "7z",
          source = "GhostlyDark/MM-Reloaded",
          asset = "rt64%.zip%.001$",
          dest = "~/.config/Zelda64Recompiled/mods",
          note = "Zelda 64: Recompiled loads .rtz texture packs from its mods folder; toggle it in the game's Mods menu.",
        },
      },
    },

    smw = {
      name = "Super Mario World",
      platform = "SNES",
      romName = "SUPER MARIOWORLD",
      romExts = { "smc", "sfc" },
      mods = {
        {
          id = "cp2",
          name = "SMW Central Production 2 (ROM hack)",
          kind = "direct-url",
          target = "rom-patch",
          format = "zip",
          source = "https://dl.smwcentral.net/30718/SMWCP2.zip",
          patchExt = "bps",
          note = "Apply the .bps to a clean, unheadered US Super Mario World ROM you own.",
        },
      },
    },

    alttp = {
      name = "The Legend of Zelda: A Link to the Past",
      platform = "SNES",
      romName = "THE LEGEND OF ZELDA",
      romExts = { "smc", "sfc" },
      mods = {
        {
          id = "redux",
          name = "A Link to the Past Redux (ROM hack)",
          kind = "github-release",
          target = "rom-patch",
          format = "zip",
          source = "ShadowOne333/A-Link-to-the-Past-Redux",
          asset = "Redux%.zip$",
          patchExt = "ips",
          note = "Apply the .ips to an unheadered USA A Link to the Past ROM you own.",
        },
      },
    },
    -- GameCube, through Dolphin. `gameId` is the disc id Dolphin names the
    -- texture folder after; it is only the fallback, since both packs below
    -- already carry the right folder at the top of their archive.
    mariokartwii = {
      name = "Mario Kart Wii",
      platform = "Wii",
      gameId = "RMCE01",
      mods = {
        {
          id = "reloaded",
          name = "MKWii Reloaded (HD texture pack)",
          kind = "github-release",
          target = "dolphin-textures",
          format = "7z",
          source = "GhostlyDark/MKWii-Reloaded",
          asset = "dds%.7z$",
          note = "Needs 'Load custom textures' on in Dolphin -- gaming.emulation.dolphin.settings.hiresTextures does that.",
        },
      },
    },

    kirbyairride = {
      name = "Kirby Air Ride",
      platform = "GameCube",
      gameId = "GKYE01",
      mods = {
        {
          id = "uhd",
          name = "Kirby Air Ride UHD (texture pack)",
          kind = "github-release",
          target = "dolphin-textures",
          format = "7z",
          source = "qashto/Kirby_Air_Ride_UHD_Texture_Pack",
          asset = "^GKY%.7z$",
          note = "Needs 'Load custom textures' on in Dolphin -- gaming.emulation.dolphin.settings.hiresTextures does that.",
        },
      },
    },

    twilightprincess = {
      name = "The Legend of Zelda: Twilight Princess",
      platform = "GameCube",
      gameId = "GZ2E01",
      mods = {
        {
          id = "720p",
          name = "Twilight Princess 720p (texture pack)",
          kind = "github-release",
          target = "dolphin-textures",
          format = "7z",
          source = "FHArchive/ZeldaTwilightPrincess720p",
          asset = "^TwilightPrincess720p%.7z$",
          note = "The DDS build; there is also a much larger PNG one. Needs 'Load custom textures' on in Dolphin.",
        },
        {
          id = "definitive",
          name = "TP Definitive Edition+ 2.1 (HD texture pack, ~5 GB)",
          kind = "gamebanana",
          source = 714018,
          target = "dolphin-textures",
          asset = "^tpde_21_%-_part_%d",
          all = true,
          note = "The most complete HD pack (four downloads, ~5 GB). Use it instead of the 720p pack, not with it: remove Load/Textures/GZ2E01 first if that one is installed.",
        },
        {
          id = "xenoblade",
          name = "Xenoblade-style textures",
          kind = "gamebanana",
          source = 9428,
          target = "dolphin-textures",
          asset = "^tp_xenoblade%.zip$",
          note = "A painterly re-texture in the style of Xenoblade Chronicles.",
        },
      },
    },
    doubledash = {
      name = "Mario Kart: Double Dash!!",
      platform = "GameCube",
      gameId = "GM4E01",
      mods = {
        {
          id = "rerendered",
          name = "Double Dash Re-Rendered!! (HD textures + UI)",
          kind = "gamebanana",
          source = 470571,
          target = "dolphin-textures",
          variants = {
            hd = "^doubledashrerendered_.*dds_",
            png = "^doubledashrerendered_.*png_",
          },
          all = true,
          note = "Every track, kart and menu redrawn in HD. The hd variant is the DDS build (~460 MB); png is the larger source build.",
        },
      },
    },

    ttyd = {
      name = "Paper Mario: The Thousand-Year Door",
      platform = "GameCube",
      gameId = "G8ME01",
      mods = {
        {
          id = "hd-tok",
          name = "HD pack with Origami King colours",
          kind = "gamebanana",
          source = 252724,
          target = "dolphin-textures",
          note = "Invader's HD texture pack, with Mario recoloured to match The Origami King.",
        },
      },
    },

    luigismansion = {
      name = "Luigi's Mansion",
      platform = "GameCube",
      gameId = "GLMP01",
      mods = {
        {
          id = "repainted",
          name = "Luigi's Mansion Repainted 2024 (HD textures)",
          kind = "gamebanana",
          source = 552512,
          target = "dolphin-textures",
          note = "Made for the USA disc; installed for the European one here, which shares its textures.",
        },
      },
    },

    animalcrossing = {
      name = "Animal Crossing",
      platform = "GameCube",
      gameId = "GAFE01",
      mods = {
        {
          id = "hd",
          name = "Animal Crossing HD Texture Pack",
          kind = "gamebanana",
          source = 406291,
          target = "dolphin-textures",
          asset = "^ac_hd_texture_pack_%-_jan",
          note = "Villagers, furniture, UI and the town in HD.",
        },
      },
    },

    pikmin2 = {
      name = "Pikmin 2",
      platform = "GameCube",
      gameId = "GPVE01",
      mods = {
        {
          id = "cat-eyes",
          name = "Cat-eyed Pikmin",
          kind = "gamebanana",
          source = 636786,
          target = "dolphin-textures",
          note = "Gives every Pikmin cat eyes.",
        },
      },
    },

    pokemonxd = {
      name = "Pokémon XD: Gale of Darkness",
      platform = "GameCube",
      gameId = "GXXE01",
      mods = {
        {
          id = "modern-sprites",
          name = "Modern Pokémon sprites",
          kind = "gamebanana",
          source = 683919,
          target = "dolphin-textures",
          asset = "^pokemon_sprites_",
          note = "Replaces the menu sprites with the modern artwork.",
        },
      },
    },

    -- Super NES / NES ROM hacks: the patch is applied to the ROM below, and
    -- the result lands in its own folder as a new tile.
    earthbound = {
      name = "EarthBound",
      platform = "SNES",
      rom = "SNES/EarthBound/EarthBound (USA).sfc",
      mods = {
        {
          id = "redux",
          name = "MaternalBound Redux (ROM hack)",
          kind = "github-release",
          target = "rom-patch",
          format = "raw",
          source = "ShadowOne333/MaternalBound-Redux",
          asset = "^MaternalBound%-Redux%.bps$",
          patchExt = "bps",
          romOut = "EarthBound Redux",
          note = "Restored uncensored graphics, a running button, a bigger inventory and many fixes. Shows up as its own 'EarthBound Redux' tile after Steam restarts.",
        },
      },
    },

    zelda2 = {
      name = "Zelda II: The Adventure of Link",
      platform = "NES",
      rom = "NES/Zelda 2 - The Adventure of Link (U).nes",
      mods = {
        {
          id = "redux",
          name = "Zelda II Redux (ROM hack)",
          kind = "github-release",
          target = "rom-patch",
          format = "zip",
          source = "ShadowOne333/Zelda2-Redux",
          asset = "^Zelda2%-Redux%.zip$",
          patchExt = "ips",
          patchName = "^Zelda2%-Redux%.ips$",
          romOut = "Zelda II Redux",
          note = "Rebalanced, less grindy, with new graphics and a proper map. Shows up as its own 'Zelda II Redux' tile after Steam restarts.",
        },
      },
    },

    -- Switch, through Ryujinx. Kenji-NX's patches carry every game version.
    mariowonder = {
      name = "Super Mario Bros. Wonder",
      platform = "Switch",
      titleId = "010015100B514000",
      mods = {
        {
          id = "no-bloom",
          name = "Disable Bloom (sharper picture)",
          kind = "github-archive",
          source = "Kenji-NX/switch-pchtxt-mods",
          target = "ryujinx-mods",
          path = "Super Mario Bros. Wonder/010015100B514000/Disable Bloom",
          note = "Turn it off again in Ryujinx: right-click the game > Manage Mods.",
        },
        {
          id = "no-fog",
          name = "Disable Fog",
          kind = "github-archive",
          source = "Kenji-NX/switch-pchtxt-mods",
          target = "ryujinx-mods",
          path = "Super Mario Bros. Wonder/010015100B514000/Disable Fog/Disable Fog v2",
          note = "Removes the distance fog.",
        },
        {
          id = "no-florian",
          name = "No Prince Florian (silent companion)",
          kind = "github-archive",
          source = "Kenji-NX/switch-pchtxt-mods",
          target = "ryujinx-mods",
          path = "Super Mario Bros. Wonder/010015100B514000/No Prince Florian",
          note = "Prince Florian stops commenting during levels.",
        },
      },
    },
  },
}
