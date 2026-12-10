# gaming.* option reference

Every option this setup declares, with its type and default. Generated from the evaluated example system (`nix flake check`), so the defaults are the real ones. The authoritative source for a single option is `nixos-option gaming.<name>`.

`<none>` means the option has **no default** and must be set. Boolean options default to `false` unless shown otherwise. Defaults are shown as Nix/JSON values. A few defaults are computed from the config (for example `gamesPath` follows `gaming.user`), so they show the value from this repository's example system.

## The options you will usually set

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.couchMode` | `bool` | `false` | Whether to enable a ready couch console: Steam, every emulator as Steam tiles, controllers, Big Picture at login and the Emulator Settings tile . |
| `gaming.user` | `str` | `<none>` | The account that plays. |
| `gaming.gamesDir` | `str` | `"~/Games"` | Where all your game files live. |
| `gaming.gamesPath` | `str` | `"/home/alex/Games"` | Absolute path of `gamesDir`. |
| `gaming.frontend` | `enum` | `"none"` | An emulation front-end that organises and launches ROMs across multiple emulators. |
| `gaming.windowManager` | `str` | `"none"` | The window manager the session runs, if one: "openbox" and other X11 window managers, or "mango" (Wayland). |
| `gaming.terminal` | `enum` | `"kitty"` | Terminal the terminal-based game launchers open in. |
| `gaming.steam` | `bool` | `true` | Whether to enable Steam (Valve's store and launcher). |
| `gaming.heroic` | `bool` | `false` | Whether to enable Heroic Games Launcher (launcher for Epic, GOG and Amazon). |
| `gaming.itch` | `bool` | `false` | Whether to enable itch.io (indie game store and launcher). |
| `gaming.lutris` | `bool` | `false` | Whether to enable Lutris (launcher for GOG, Epic, Ubisoft and more). |
| `gaming.extraPackages` | `listOf` | `[]` | Extra gaming programs to install, by package name. |
| `gaming.emulation.bundle` | `enum` | `"none"` | Which group of consoles to show. |
| `gaming.emulation.saveDir` | `str` | `"~/Games/Saves"` | One folder that holds every emulator's save data. |
| `gaming.console.enable` | `bool` | `false` | Whether to enable console mode: Steam Big Picture at login, power button sleeps. |
| `gaming.decky.enable` | `bool` | `false` | Whether to enable Decky Loader (plugins in Big Picture's Quick Access menu). |
| `gaming.settingsApp.enable` | `bool` | `false` | A fullscreen, controller-friendly window for the emulators' graphics and performance settings and the mod manager, also as a tile in Steam Big Picture. |
| `gaming.gameLauncher.enable` | `bool` | `false` | Whether to enable the Game Launcher (ROMs, Steam and desktop games, controller friendly). |
| `gaming.playTogether.enable` | `bool` | `false` | Friends can join games through Steam Remote Play Together, ROM tiles and emulators included: with a stand-in Steam game set, from Steam's own Guide menu, otherwise via the play-tog… |
| `gaming.remotePlay.enable` | `bool` | `false` | Lets you play this computer's Steam games on a phone, tablet, TV or laptop running the free Steam Link app. |
| `gaming.voiceChat.enable` | `bool` | `false` | Whether to enable voice chat in Matrix rooms from Big Picture (Element in the background, a Quick Access panel). |
| `gaming.wiimote.pad.enable` | `bool` | `false` | Each paired Wii Remote (with Nunchuk or Classic Controller) works as a pad in Steam Big Picture and games, one player per remote. |
| `gaming.secrets.steamgriddbApiKey` | `str` | `""` | SteamGridDB API key (steamgriddb.com, Preferences > API). |

## Full reference

### gaming.bigpicture

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.bigpicture.appDispatches` | `attrsOf` | `{}` | Extra bigpicture-retroarch dispatch keys: name -> command. |
| `gaming.bigpicture.parts.library` | `bool` | `true` | Install bigpicture-retroarch, the emulator dispatch used by every ROM shortcut in Steam. |
| `gaming.bigpicture.playTogetherRedirect` | `separatedString` | `""` | Shell run at the top of bigpicture-retroarch, before anything else (set by gaming/streaming/play-together.nix). |
| `gaming.bigpicture.steamShortcuts.apps` | `attrsOf` | `{}` | Extra non-Steam shortcuts written alongside the ROM ones. |
| `gaming.bigpicture.steamShortcuts.artFitInterval` | `str` | `"1d"` | How often the background timer makes Steam-sized copies of new local artwork (systemd time span). |
| `gaming.bigpicture.steamShortcuts.artLibrary` | `nullOr` | `null` | A folder of hand-picked tile art: library.tsv with rows "platform<TAB>tile title<TAB>slot<TAB>file" (slots: portrait, wide, hero, logo) next to the images. |
| `gaming.bigpicture.steamShortcuts.enable` | `bool` | `false` | Writes shortcuts.vdf directly, so every ROM in an enabled emulation platform's folder shows up as an ordinary Steam library tile, launched through the same bigpicture-retroarch dis… |
| `gaming.bigpicture.steamShortcuts.hideExtensions` | `attrsOf` | `{}` | Per platform key, file types (without the dot) that get no Steam tile, e.g. |
| `gaming.bigpicture.steamShortcuts.romOverrides` | `attrsOf` | `{}` | Per-ROM launch overrides: a ROM whose Steam tile would otherwise launch its platform emulator instead runs `exe` (with `args`). |
| `gaming.bigpicture.steamShortcuts.syncInterval` | `str` | `"60min"` | How often the background timer refreshes the ROM shortcuts (systemd time span). |

### gaming.console

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.console.enable` | `bool` | `false` | Whether to enable console mode: Steam Big Picture at login, power button sleeps. |
| `gaming.console.hideCursor` | `bool` | `true` | Hide the mouse pointer from login on (Big Picture, emulators, every game); it shows again while the mouse moves and hides after a second still. |
| `gaming.console.screencastOutput` | `str` | `"HDMI-A-2"` | DRM connector Steam's -pipewire screencast captures (ChillPuter's TV). |
| `gaming.console.steamHooks.bwrapArgs` | `listOf` | `[]` | Extra bubblewrap arguments for Steam's sandbox (e.g. |
| `gaming.console.steamHooks.exitCommands` | `listOf` | `[]` | ExecStopPost commands of the Big Picture autostart unit (run when Steam ends). |
| `gaming.console.steamHooks.preBwrapCmds` | `separatedString` | `""` | Shell run before Steam's sandbox starts, every launch. |
| `gaming.console.steamOSMode` | `bool` | `false` | Start Big Picture with -steamos3, Steam's SteamOS mode: it adds the Bluetooth (pair headphones and pads from the couch), Internet and Display pages to Settings. |
| `gaming.console.steamSettings` | `attrsOf` | `{}` | Steam client settings pinned in every Steam user's localconfig.vdf before Big Picture starts (scripts/steam/steam-input-settings.py). |

### gaming.controllers

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.controllers.autoconnect` | `enum` | `"autoconnect"` | How hard the host works to pull a known Bluetooth pad back. |
| `gaming.controllers.chords.enable` | `bool` | `false` | Whether to enable controller hold-chords for reaching other features (power menu, on-screen keyboard, pairing, Wi-Fi) without a keyboard. |
| `gaming.controllers.chords.gameChords` | `bool` | `false` | Whether to enable in-game overlay and quit chords (Guide+Back, Guide+RB). |
| `gaming.controllers.chords.guideOverlay` | `bool` | `true` | Whether to enable a Guide tap in a game also sending Shift+Tab (Steam's overlay key). |
| `gaming.controllers.chords.holdMillis` | `positiveInt` | `1200` | How long a chord (Guide + another button) must be held, in milliseconds, before it fires -- kept slow deliberately so none of them can trigger by accident. |
| `gaming.controllers.chords.osk` | `bool` | `false` | Whether to enable Guide+West presses O, for an on-screen keyboard bound to it. |
| `gaming.controllers.chords.powerMenu` | `bool` | `false` | Whether to enable Guide+Start presses P, for a power menu bound to it. |
| `gaming.controllers.chords.wifi` | `bool` | `false` | Whether to enable Guide+LB presses W, for a Wi-Fi picker bound to it. |
| `gaming.controllers.enable` | `bool` | `false` | Whether to enable controller support. |
| `gaming.controllers.escapeHatch` | `intBetween` | `0` | Hold Guide+B for just over a second to switch to this virtual terminal (a normal text login) -- a way out of any fullscreen kiosk (gamescope-on-a-TTY or a Hyprland/Sway kiosk) that… |
| `gaming.controllers.joycond` | `bool` | `true` | Whether to enable joycond (Nintendo Joy-Con pairing). |
| `gaming.controllers.mouse` | `bool` | `false` | Whether to enable using the pad as a mouse when no game is running. |
| `gaming.controllers.nav` | `bool` | `true` | Whether to enable using the pad to navigate the TUIs. |
| `gaming.controllers.trust` | `bool` | `true` | Whether to enable trusting paired pads (reconnect without a pairing agent). |
| `gaming.controllers.xpadneo` | `bool` | `true` | Whether to enable the xpadneo driver (Xbox/8BitDo rumble and buttons). |

### gaming.couchMode

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.couchMode` | `bool` | `false` | Whether to enable a ready couch console: Steam, every emulator as Steam tiles, controllers, Big Picture at login and the Emulator Settings tile . |

### gaming.decky

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.decky.builtPlugins` | `listOf` | `["/nix/store/aarxmksk1bf5hp4r31r006286fxvbm7f-decky-couch-settings-0.1…` | Plugins built by Nix: packages whose top-level folders are Decky plugin folders. |
| `gaming.decky.enable` | `bool` | `false` | Whether to enable Decky Loader (plugins in Big Picture's Quick Access menu). |
| `gaming.decky.plugins` | `listOf` | `["/nix/store/x02r9xvlcdlyzz9qbq6nwb205s9jg88b-decky-steamgriddb-1.8.1.…` | Plugin zips (Decky store format) installed at start when that plugin is missing. |

### gaming.emulation

#### gaming.emulation.azahar

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.azahar.settings.asyncShaders` | `bool` | `false` | Build shaders in the background to reduce stutter, at a small risk of visual glitches. |
| `gaming.emulation.azahar.settings.audioEmulation` | `enum` | `"HLE"` | How the 3DS sound chip is run. |
| `gaming.emulation.azahar.settings.audioStretching` | `bool` | `true` | Adjust audio speed with the emulation so sound stays in sync. |
| `gaming.emulation.azahar.settings.cpuClock` | `int` | `100` | Emulated CPU speed. |
| `gaming.emulation.azahar.settings.cpuJit` | `bool` | `true` | Translate the 3DS CPU on the fly for much better speed. |
| `gaming.emulation.azahar.settings.diskShaderCache` | `bool` | `true` | Keep compiled shaders on disk so later runs avoid stutter. |
| `gaming.emulation.azahar.settings.fullscreen` | `bool` | `false` | Open games full screen instead of in a window. |
| `gaming.emulation.azahar.settings.gameMode` | `bool` | `true` | Ask the system for a performance boost while the game runs. |
| `gaming.emulation.azahar.settings.graphicsApi` | `enum` | `"OpenGL"` | How Azahar draws the picture. |
| `gaming.emulation.azahar.settings.integerScaling` | `bool` | `false` | Scale only by whole numbers, keeping pixels crisp at the cost of some screen space. |
| `gaming.emulation.azahar.settings.new3ds` | `bool` | `true` | Emulate the faster New 3DS, which some games require. |
| `gaming.emulation.azahar.settings.resolutionFactor` | `int` | `1` | Render scale. |
| `gaming.emulation.azahar.settings.textureFilter` | `enum` | `"No Filter"` | Optional texture sharpening filters. |
| `gaming.emulation.azahar.settings.vsync` | `bool` | `true` | Sync drawing to the monitor to stop screen tearing. |

#### gaming.emulation.bundle

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.bundle` | `enum` | `"none"` | Which group of consoles to show. |

#### gaming.emulation.cemu

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.cemu.graphics.antiAliasing` | `enum` | `"auto"` | Edge smoothing. |
| `gaming.emulation.cemu.graphics.drawDistance` | `enum` | `"High (1.25x)"` | How far away grass, trees, buildings and enemies keep their detailed form. |
| `gaming.emulation.cemu.graphics.fpsLimit` | `enum` | `"60FPS Limit (Default)"` | FPS++ lifts the game's 30fps cap. |
| `gaming.emulation.cemu.graphics.otherResolution` | `enum` | `"native"` | Render resolution for the Wii U games with a resolution pack besides Breath of the Wild: Bayonetta 2, Mario Kart 8, The Wind Waker HD, Pikmin 3, Pokkén Tournament and Paper Mario:… |
| `gaming.emulation.cemu.graphics.resolution` | `enum` | `"2560x1440 (2K)"` | What the game renders at internally, before it is scaled to the screen. |
| `gaming.emulation.cemu.graphics.shadowDrawDistance` | `enum` | `"Very High (Recommended)"` | How far from Link shadows keep being drawn. |
| `gaming.emulation.cemu.graphics.shadows` | `enum` | `"High (200%)"` | Shadow map resolution. |
| `gaming.emulation.cemu.settings.asyncCompile` | `bool` | `true` | Build shaders in the background to reduce stutter, at a small risk of visual glitches. |
| `gaming.emulation.cemu.settings.audioApi` | `enum` | `"Cubeb"` | How Cemu sends sound to the system. |
| `gaming.emulation.cemu.settings.audioDelay` | `int` | `2` | Small delay to keep sound in step with the picture. |
| `gaming.emulation.cemu.settings.downscaleFilter` | `enum` | `"Linear"` | How the picture is shrunk when the window is smaller than the render size. |
| `gaming.emulation.cemu.settings.fullscreenScaling` | `enum` | `"Keep aspect ratio"` | Keep the picture's shape in full screen, or stretch it to fill the display. |
| `gaming.emulation.cemu.settings.graphicApi` | `enum` | `"Vulkan"` | How Cemu draws the picture. |
| `gaming.emulation.cemu.settings.gx2DrawdoneSync` | `bool` | `true` | Accurate GPU sync that most games need. |
| `gaming.emulation.cemu.settings.tvChannels` | `enum` | `"Stereo"` | How many audio channels to output for the TV. |
| `gaming.emulation.cemu.settings.tvVolume` | `int` | `50` | Cemu's own TV volume, from 0 to 100. |
| `gaming.emulation.cemu.settings.upscaleFilter` | `enum` | `"Bicubic (Hermite)"` | How the picture is enlarged. |
| `gaming.emulation.cemu.settings.vsync` | `enum` | `"Off"` | How drawing syncs to the monitor. |

#### gaming.emulation.dolphin

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.dolphin.gameSettings` | `attrsOf` | `{}` | Per-game Dolphin settings by disc ID, merged into GameSettings/<ID>.ini: codes are only added, never removed, so codes added by hand stay. |
| `gaming.emulation.dolphin.settings.anisotropy` | `enum` | `"Default"` | Sharpen receding textures. |
| `gaming.emulation.dolphin.settings.aspectRatio` | `enum` | `"Auto"` | The shape of the picture. |
| `gaming.emulation.dolphin.settings.audioBackend` | `enum` | `"Cubeb"` | How Dolphin sends sound to the system. |
| `gaming.emulation.dolphin.settings.dualCore` | `bool` | `false` | Use a second CPU core for faster emulation. |
| `gaming.emulation.dolphin.settings.fastDepth` | `bool` | `true` | A speed-up that is correct for nearly every game. |
| `gaming.emulation.dolphin.settings.fullscreen` | `bool` | `false` | Open games full screen instead of in a window. |
| `gaming.emulation.dolphin.settings.gcControllerPorts` | `intBetween` | `2` | How many GameCube ports have a controller plugged in (players who can join). |
| `gaming.emulation.dolphin.settings.hiresTextures` | `bool` | `false` | Use HD texture packs from Dolphin's Load/Textures folder. |
| `gaming.emulation.dolphin.settings.internalResolution` | `int` | `1` | Render scale. |
| `gaming.emulation.dolphin.settings.msaa` | `enum` | `"1x"` | Smooth jagged edges. |
| `gaming.emulation.dolphin.settings.precompileShaders` | `bool` | `false` | Build every shader already known (from the shader cache) while the game loads, so they don't compile mid-game. |
| `gaming.emulation.dolphin.settings.renderer` | `enum` | `"OpenGL"` | How Dolphin draws the picture. |
| `gaming.emulation.dolphin.settings.shaderCache` | `bool` | `true` | Keep compiled shaders on disk so later runs avoid stutter. |
| `gaming.emulation.dolphin.settings.shaderCompilation` | `enum` | `"Synchronous"` | How new shaders are built. |
| `gaming.emulation.dolphin.settings.vsync` | `bool` | `false` | Sync drawing to the monitor to stop screen tearing. |
| `gaming.emulation.dolphin.settings.widescreenCodes` | `bool` | `false` | Switch on the 16:9 codes Dolphin ships for 4:3 games (Wind Waker, Twilight Princess, Kirby Air Ride, Mario Kart: Double Dash!!, Paper Mario: TTYD, Pikmin 2, Mario Party 4-6 and 8,… |
| `gaming.emulation.dolphin.settings.widescreenHack` | `bool` | `false` | Render 4:3 games in 16:9 by widening the camera. |

#### gaming.emulation.duckstation

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.duckstation.settings.aspectRatio` | `enum` | `"Auto (Game Native)"` | The shape of the picture. |
| `gaming.emulation.duckstation.settings.audioBackend` | `enum` | `"Cubeb"` | How DuckStation sends sound to the system. |
| `gaming.emulation.duckstation.settings.executionMode` | `enum` | `"Recompiler"` | How the PlayStation CPU is run. |
| `gaming.emulation.duckstation.settings.fastmemMode` | `enum` | `"MMap"` | Speed up memory access. |
| `gaming.emulation.duckstation.settings.msaa` | `enum` | `"Off"` | Smooth jagged polygon edges. |
| `gaming.emulation.duckstation.settings.pgxp` | `bool` | `false` | Fix the wobbling textures and jittering geometry common on the original PlayStation. |
| `gaming.emulation.duckstation.settings.renderer` | `enum` | `"Automatic"` | How DuckStation draws the picture. |
| `gaming.emulation.duckstation.settings.resolutionScale` | `int` | `1` | Render scale. |
| `gaming.emulation.duckstation.settings.rewind` | `bool` | `false` | Allow rewinding gameplay at any moment. |
| `gaming.emulation.duckstation.settings.startFullscreen` | `bool` | `false` | Open games full screen instead of in a window. |
| `gaming.emulation.duckstation.settings.textureFilter` | `enum` | `"Nearest"` | Nearest keeps the sharp, blocky look of the original; Bilinear smooths it. |
| `gaming.emulation.duckstation.settings.vsync` | `bool` | `false` | Sync drawing to the monitor to stop screen tearing. |

#### gaming.emulation.gopher64

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.gopher64.settings.crt` | `bool` | `false` | Scanlines and a CRT-style picture. |
| `gaming.emulation.gopher64.settings.fullscreen` | `bool` | `false` | Start games fullscreen. |
| `gaming.emulation.gopher64.settings.integerScaling` | `bool` | `false` | Only scale the picture by whole numbers, with black borders where it doesn't fill the screen. |
| `gaming.emulation.gopher64.settings.ssaa` | `bool` | `false` | Render at twice the resolution and scale down, smoothing jagged edges. |
| `gaming.emulation.gopher64.settings.upscale` | `enum` | `1` | Internal resolution as a multiple of the N64's 320x240: 4x is 1280x960, 8x is 2560x1920 (sharp on a 4K screen). |
| `gaming.emulation.gopher64.settings.vsync` | `bool` | `true` | Sync frames to the screen's refresh: no tearing. |
| `gaming.emulation.gopher64.settings.widescreen` | `bool` | `false` | Stretch the 3D view to 16:9. |

#### gaming.emulation.gopher64Version

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.gopher64Version` | `enum` | `"1.2.4"` | Which gopher64 build to use. |

#### gaming.emulation.menus

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.menus` | `attrsOf` | `{}` | Menu settings per emulator, filled in by the emulator modules. |

#### gaming.emulation.mods

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.mods.enable` | `bool` | `false` | Install a manager for game mods: HD texture packs, native-port mods and ROM-hack patches. |
| `gaming.emulation.mods.games` | `listOf` | `["mario64","oot","majora","smw","alttp","earthbound","zelda2","kirbyai…` | Which games the mod manager covers. |
| `gaming.emulation.mods.modsDir` | `str` | `"~/Games/Mods"` | Where downloaded mods, caches and patched ROMs are kept. |
| `gaming.emulation.mods.nativePorts` | `bool` | `false` | Also install the native PC ports that support mods: sm64ex, sm64coopdx, 2 Ship 2 Harkinian and Zelda 64 Recomp. |

#### gaming.emulation.pcsx2

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.pcsx2.settings.aspectRatio` | `enum` | `"Auto 4:3/3:2"` | The shape of the picture. |
| `gaming.emulation.pcsx2.settings.audioBackend` | `enum` | `"Cubeb"` | How PCSX2 sends sound to the system. |
| `gaming.emulation.pcsx2.settings.audioBuffer` | `int` | `50` | Larger values are more crackle-proof but add sound delay. |
| `gaming.emulation.pcsx2.settings.blending` | `enum` | `"Basic"` | Higher settings fix effects some games get wrong, at a performance cost. |
| `gaming.emulation.pcsx2.settings.eeRecompiler` | `bool` | `true` | Translate the main CPU on the fly for much better speed. |
| `gaming.emulation.pcsx2.settings.fastmem` | `bool` | `true` | A speed-up that is safe on most systems. |
| `gaming.emulation.pcsx2.settings.frameLimit` | `bool` | `true` | Hold games at their intended speed. |
| `gaming.emulation.pcsx2.settings.mtvu` | `bool` | `false` | Move vector work to another thread for more speed. |
| `gaming.emulation.pcsx2.settings.renderer` | `enum` | `"Auto"` | How PCSX2 draws the picture. |
| `gaming.emulation.pcsx2.settings.startFullscreen` | `bool` | `false` | Open games full screen instead of in a window. |
| `gaming.emulation.pcsx2.settings.textureFilter` | `enum` | `"PS2 default"` | How textures are smoothed when scaled up. |
| `gaming.emulation.pcsx2.settings.upscale` | `enum` | `"1x"` | Render scale. |
| `gaming.emulation.pcsx2.settings.vsync` | `bool` | `false` | Sync drawing to the monitor to stop screen tearing. |
| `gaming.emulation.pcsx2.settings.vuRecompiler` | `bool` | `true` | Translate the vector unit on the fly for much better speed. |

#### gaming.emulation.platforms

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.platforms.amiga.enable` | `bool` | `false` | Whether to enable Amiga emulation. |
| `gaming.emulation.platforms.arcade.emulator` | `enum` | `"MAME"` | Which emulator to use for Arcade (MAME). |
| `gaming.emulation.platforms.arcade.enable` | `bool` | `false` | Whether to enable Arcade (MAME) emulation. |
| `gaming.emulation.platforms.atari2600.emulator` | `enum` | `"RetroArch (Stella)"` | Which emulator to use for Atari 2600. |
| `gaming.emulation.platforms.atari2600.enable` | `bool` | `false` | Whether to enable Atari 2600 emulation. |
| `gaming.emulation.platforms.atari7800.enable` | `bool` | `false` | Whether to enable Atari 7800 emulation. |
| `gaming.emulation.platforms.atarist.enable` | `bool` | `false` | Whether to enable Atari ST emulation. |
| `gaming.emulation.platforms.c64.enable` | `bool` | `false` | Whether to enable Commodore 64 emulation. |
| `gaming.emulation.platforms.dos.emulator` | `enum` | `"DOSBox"` | Which emulator to use for DOS. |
| `gaming.emulation.platforms.dos.enable` | `bool` | `false` | Whether to enable DOS emulation. |
| `gaming.emulation.platforms.dreamcast.enable` | `bool` | `false` | Whether to enable Dreamcast emulation. |
| `gaming.emulation.platforms.gamegear.emulator` | `enum` | `"RetroArch (Genesis Plus GX)"` | Which emulator to use for Game Gear. |
| `gaming.emulation.platforms.gamegear.enable` | `bool` | `false` | Whether to enable Game Gear emulation. |
| `gaming.emulation.platforms.gb.emulator` | `enum` | `"RetroArch (Gambatte)"` | Which emulator to use for Game Boy. |
| `gaming.emulation.platforms.gb.enable` | `bool` | `false` | Whether to enable Game Boy emulation. |
| `gaming.emulation.platforms.gba.emulator` | `enum` | `"RetroArch (mGBA)"` | Which emulator to use for Game Boy Advance. |
| `gaming.emulation.platforms.gba.enable` | `bool` | `false` | Whether to enable Game Boy Advance emulation. |
| `gaming.emulation.platforms.gbc.emulator` | `enum` | `"RetroArch (Gambatte)"` | Which emulator to use for Game Boy Color. |
| `gaming.emulation.platforms.gbc.enable` | `bool` | `false` | Whether to enable Game Boy Color emulation. |
| `gaming.emulation.platforms.gc.enable` | `bool` | `false` | Whether to enable GameCube emulation. |
| `gaming.emulation.platforms.genesis.emulator` | `enum` | `"RetroArch (Genesis Plus GX)"` | Which emulator to use for Genesis / Mega Drive. |
| `gaming.emulation.platforms.genesis.enable` | `bool` | `false` | Whether to enable Genesis / Mega Drive emulation. |
| `gaming.emulation.platforms.mastersystem.emulator` | `enum` | `"RetroArch (Genesis Plus GX)"` | Which emulator to use for Master System. |
| `gaming.emulation.platforms.mastersystem.enable` | `bool` | `false` | Whether to enable Master System emulation. |
| `gaming.emulation.platforms.msx.enable` | `bool` | `false` | Whether to enable MSX emulation. |
| `gaming.emulation.platforms.n3ds.enable` | `bool` | `false` | Whether to enable Nintendo 3DS emulation. |
| `gaming.emulation.platforms.n64.emulator` | `enum` | `"RetroArch (Mupen64Plus-Next)"` | Which emulator to use for Nintendo 64. |
| `gaming.emulation.platforms.n64.enable` | `bool` | `false` | Whether to enable Nintendo 64 emulation. |
| `gaming.emulation.platforms.nds.emulator` | `enum` | `"RetroArch (melonDS)"` | Which emulator to use for Nintendo DS. |
| `gaming.emulation.platforms.nds.enable` | `bool` | `false` | Whether to enable Nintendo DS emulation. |
| `gaming.emulation.platforms.neogeo.emulator` | `enum` | `"RetroArch (FinalBurn Neo)"` | Which emulator to use for Neo Geo. |
| `gaming.emulation.platforms.neogeo.enable` | `bool` | `false` | Whether to enable Neo Geo emulation. |
| `gaming.emulation.platforms.nes.emulator` | `enum` | `"RetroArch (Mesen)"` | Which emulator to use for NES. |
| `gaming.emulation.platforms.nes.enable` | `bool` | `false` | Whether to enable NES emulation. |
| `gaming.emulation.platforms.ngpc.emulator` | `enum` | `"Mednafen"` | Which emulator to use for Neo Geo Pocket. |
| `gaming.emulation.platforms.ngpc.enable` | `bool` | `false` | Whether to enable Neo Geo Pocket emulation. |
| `gaming.emulation.platforms.ps1.emulator` | `enum` | `"RetroArch (SwanStation)"` | Which emulator to use for PlayStation. |
| `gaming.emulation.platforms.ps1.enable` | `bool` | `false` | Whether to enable PlayStation emulation. |
| `gaming.emulation.platforms.ps2.enable` | `bool` | `false` | Whether to enable PlayStation 2 emulation. |
| `gaming.emulation.platforms.ps3.enable` | `bool` | `false` | Whether to enable PlayStation 3 emulation. |
| `gaming.emulation.platforms.psp.enable` | `bool` | `false` | Whether to enable PSP emulation. |
| `gaming.emulation.platforms.saturn.emulator` | `enum` | `"RetroArch (Beetle Saturn)"` | Which emulator to use for Saturn. |
| `gaming.emulation.platforms.saturn.enable` | `bool` | `false` | Whether to enable Saturn emulation. |
| `gaming.emulation.platforms.scummvm.enable` | `bool` | `false` | Whether to enable ScummVM emulation. |
| `gaming.emulation.platforms.snes.emulator` | `enum` | `"RetroArch (Snes9x)"` | Which emulator to use for SNES. |
| `gaming.emulation.platforms.snes.enable` | `bool` | `false` | Whether to enable SNES emulation. |
| `gaming.emulation.platforms.switch.enable` | `bool` | `false` | Whether to enable Switch emulation. |
| `gaming.emulation.platforms.tg16.emulator` | `enum` | `"RetroArch (Beetle PCE)"` | Which emulator to use for TurboGrafx-16 / PC Engine. |
| `gaming.emulation.platforms.tg16.enable` | `bool` | `false` | Whether to enable TurboGrafx-16 / PC Engine emulation. |
| `gaming.emulation.platforms.virtualboy.emulator` | `enum` | `"RetroArch (Beetle VB)"` | Which emulator to use for Virtual Boy. |
| `gaming.emulation.platforms.virtualboy.enable` | `bool` | `false` | Whether to enable Virtual Boy emulation. |
| `gaming.emulation.platforms.vita.enable` | `bool` | `false` | Whether to enable PS Vita emulation. |
| `gaming.emulation.platforms.wii.enable` | `bool` | `false` | Whether to enable Wii emulation. |
| `gaming.emulation.platforms.wiiu.enable` | `bool` | `false` | Whether to enable Wii U emulation. |
| `gaming.emulation.platforms.wonderswan.emulator` | `enum` | `"Mednafen"` | Which emulator to use for WonderSwan. |
| `gaming.emulation.platforms.wonderswan.enable` | `bool` | `false` | Whether to enable WonderSwan emulation. |

#### gaming.emulation.ppsspp

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.ppsspp.settings.anisotropy` | `enum` | `"4x"` | Sharpen receding textures. |
| `gaming.emulation.ppsspp.settings.autoFrameSkip` | `bool` | `false` | Let PPSSPP skip frames on its own when a game runs slowly. |
| `gaming.emulation.ppsspp.settings.backend` | `enum` | `"OpenGL"` | How PPSSPP draws the picture. |
| `gaming.emulation.ppsspp.settings.cpuCore` | `enum` | `"JIT"` | How the PSP CPU is run. |
| `gaming.emulation.ppsspp.settings.crop16x9` | `bool` | `true` | Remove the black bars some games draw, filling a widescreen display. |
| `gaming.emulation.ppsspp.settings.fastMemory` | `bool` | `true` | A speed-up that is safe for nearly every game. |
| `gaming.emulation.ppsspp.settings.frameSkip` | `int` | `0` | Skip this many frames when the game cannot keep up. |
| `gaming.emulation.ppsspp.settings.fullscreen` | `bool` | `false` | Open games full screen instead of in a window. |
| `gaming.emulation.ppsspp.settings.inflightFrames` | `int` | `2` | How many frames the GPU may queue. |
| `gaming.emulation.ppsspp.settings.internalResolution` | `int` | `0` | Render scale, where 0 is automatic and 1 is native. |
| `gaming.emulation.ppsspp.settings.multiThreading` | `bool` | `true` | Spread rendering work across CPU cores. |
| `gaming.emulation.ppsspp.settings.shaderCache` | `bool` | `true` | Keep compiled shaders on disk so later runs avoid stutter. |
| `gaming.emulation.ppsspp.settings.soundEnable` | `bool` | `true` | Play game audio. |
| `gaming.emulation.ppsspp.settings.textureFiltering` | `enum` | `"Auto"` | How textures are smoothed when scaled up. |
| `gaming.emulation.ppsspp.settings.vsync` | `bool` | `true` | Sync drawing to the monitor to stop screen tearing. |

#### gaming.emulation.retroachievements

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.retroachievements.clients` | `listOf` | `[]` | RetroAchievements-capable clients to configure, computed by emulation.nix from the selected emulators. |
| `gaming.emulation.retroachievements.enable` | `bool` | `true` | Log installed emulators into RetroAchievements with the account in secrets. |

#### gaming.emulation.retroarch

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.retroarch.coreOptions` | `attrsOf` | `{}` | Core options per core (the core's name as RetroArch shows it), written into that core's override file on every rebuild. |
| `gaming.emulation.retroarch.cores.atari800` | `bool` | `false` | Install RetroArch's atari800 core. |
| `gaming.emulation.retroarch.cores.beetle-gba` | `bool` | `false` | Install RetroArch's beetle-gba core. |
| `gaming.emulation.retroarch.cores.beetle-lynx` | `bool` | `false` | Install RetroArch's beetle-lynx core. |
| `gaming.emulation.retroarch.cores.beetle-ngp` | `bool` | `false` | Install RetroArch's beetle-ngp core. |
| `gaming.emulation.retroarch.cores.beetle-pce` | `bool` | `false` | Install RetroArch's beetle-pce core. |
| `gaming.emulation.retroarch.cores.beetle-pce-fast` | `bool` | `false` | Install RetroArch's beetle-pce-fast core. |
| `gaming.emulation.retroarch.cores.beetle-pcfx` | `bool` | `false` | Install RetroArch's beetle-pcfx core. |
| `gaming.emulation.retroarch.cores.beetle-psx` | `bool` | `false` | Install RetroArch's beetle-psx core. |
| `gaming.emulation.retroarch.cores.beetle-psx-hw` | `bool` | `false` | Install RetroArch's beetle-psx-hw core. |
| `gaming.emulation.retroarch.cores.beetle-saturn` | `bool` | `false` | Install RetroArch's beetle-saturn core. |
| `gaming.emulation.retroarch.cores.beetle-supafaust` | `bool` | `false` | Install RetroArch's beetle-supafaust core. |
| `gaming.emulation.retroarch.cores.beetle-supergrafx` | `bool` | `false` | Install RetroArch's beetle-supergrafx core. |
| `gaming.emulation.retroarch.cores.beetle-vb` | `bool` | `false` | Install RetroArch's beetle-vb core. |
| `gaming.emulation.retroarch.cores.beetle-wswan` | `bool` | `false` | Install RetroArch's beetle-wswan core. |
| `gaming.emulation.retroarch.cores.blastem` | `bool` | `false` | Install RetroArch's blastem core. |
| `gaming.emulation.retroarch.cores.bluemsx` | `bool` | `false` | Install RetroArch's bluemsx core. |
| `gaming.emulation.retroarch.cores.bsnes` | `bool` | `false` | Install RetroArch's bsnes core. |
| `gaming.emulation.retroarch.cores.bsnes-hd` | `bool` | `false` | Install RetroArch's bsnes-hd core. |
| `gaming.emulation.retroarch.cores.bsnes-mercury` | `bool` | `false` | Install RetroArch's bsnes-mercury core. |
| `gaming.emulation.retroarch.cores.bsnes-mercury-balanced` | `bool` | `false` | Install RetroArch's bsnes-mercury-balanced core. |
| `gaming.emulation.retroarch.cores.bsnes-mercury-performance` | `bool` | `false` | Install RetroArch's bsnes-mercury-performance core. |
| `gaming.emulation.retroarch.cores.citra` | `bool` | `false` | Install RetroArch's citra core. |
| `gaming.emulation.retroarch.cores.desmume` | `bool` | `false` | Install RetroArch's desmume core. |
| `gaming.emulation.retroarch.cores.desmume2015` | `bool` | `false` | Install RetroArch's desmume2015 core. |
| `gaming.emulation.retroarch.cores.dolphin` | `bool` | `false` | Install RetroArch's dolphin core. |
| `gaming.emulation.retroarch.cores.dosbox` | `bool` | `false` | Install RetroArch's dosbox core. |
| `gaming.emulation.retroarch.cores.dosbox-pure` | `bool` | `false` | Install RetroArch's dosbox-pure core. |
| `gaming.emulation.retroarch.cores.easyrpg` | `bool` | `false` | Install RetroArch's easyrpg core. |
| `gaming.emulation.retroarch.cores.eightyone` | `bool` | `false` | Install RetroArch's eightyone core. |
| `gaming.emulation.retroarch.cores.fbalpha2012` | `bool` | `false` | Install RetroArch's fbalpha2012 core. |
| `gaming.emulation.retroarch.cores.fbneo` | `bool` | `false` | Install RetroArch's fbneo core. |
| `gaming.emulation.retroarch.cores.fceumm` | `bool` | `false` | Install RetroArch's fceumm core. |
| `gaming.emulation.retroarch.cores.flycast` | `bool` | `false` | Install RetroArch's flycast core. |
| `gaming.emulation.retroarch.cores.fmsx` | `bool` | `false` | Install RetroArch's fmsx core. |
| `gaming.emulation.retroarch.cores.freechaf` | `bool` | `false` | Install RetroArch's freechaf core. |
| `gaming.emulation.retroarch.cores.freeintv` | `bool` | `false` | Install RetroArch's freeintv core. |
| `gaming.emulation.retroarch.cores.fuse` | `bool` | `false` | Install RetroArch's fuse core. |
| `gaming.emulation.retroarch.cores.gambatte` | `bool` | `false` | Install RetroArch's gambatte core. |
| `gaming.emulation.retroarch.cores.gearcoleco` | `bool` | `false` | Install RetroArch's gearcoleco core. |
| `gaming.emulation.retroarch.cores.genesis-plus-gx` | `bool` | `false` | Install RetroArch's genesis-plus-gx core. |
| `gaming.emulation.retroarch.cores.gpsp` | `bool` | `false` | Install RetroArch's gpsp core. |
| `gaming.emulation.retroarch.cores.gw` | `bool` | `false` | Install RetroArch's gw core. |
| `gaming.emulation.retroarch.cores.handy` | `bool` | `false` | Install RetroArch's handy core. |
| `gaming.emulation.retroarch.cores.hatari` | `bool` | `false` | Install RetroArch's hatari core. |
| `gaming.emulation.retroarch.cores.jaxe` | `bool` | `false` | Install RetroArch's jaxe core. |
| `gaming.emulation.retroarch.cores.m2000` | `bool` | `false` | Install RetroArch's m2000 core. |
| `gaming.emulation.retroarch.cores.mame` | `bool` | `false` | Install RetroArch's mame core. |
| `gaming.emulation.retroarch.cores.mame2000` | `bool` | `false` | Install RetroArch's mame2000 core. |
| `gaming.emulation.retroarch.cores.mame2003` | `bool` | `false` | Install RetroArch's mame2003 core. |
| `gaming.emulation.retroarch.cores.mame2003-plus` | `bool` | `false` | Install RetroArch's mame2003-plus core. |
| `gaming.emulation.retroarch.cores.mame2010` | `bool` | `false` | Install RetroArch's mame2010 core. |
| `gaming.emulation.retroarch.cores.mame2015` | `bool` | `false` | Install RetroArch's mame2015 core. |
| `gaming.emulation.retroarch.cores.mame2016` | `bool` | `false` | Install RetroArch's mame2016 core. |
| `gaming.emulation.retroarch.cores.melonds` | `bool` | `false` | Install RetroArch's melonds core. |
| `gaming.emulation.retroarch.cores.melondsds` | `bool` | `false` | Install RetroArch's melondsds core. |
| `gaming.emulation.retroarch.cores.mesen` | `bool` | `false` | Install RetroArch's mesen core. |
| `gaming.emulation.retroarch.cores.mesen-s` | `bool` | `false` | Install RetroArch's mesen-s core. |
| `gaming.emulation.retroarch.cores.meteor` | `bool` | `false` | Install RetroArch's meteor core. |
| `gaming.emulation.retroarch.cores.mgba` | `bool` | `false` | Install RetroArch's mgba core. |
| `gaming.emulation.retroarch.cores.mrboom` | `bool` | `false` | Install RetroArch's mrboom core. |
| `gaming.emulation.retroarch.cores.mupen64plus` | `bool` | `false` | Install RetroArch's mupen64plus core. |
| `gaming.emulation.retroarch.cores.neocd` | `bool` | `false` | Install RetroArch's neocd core. |
| `gaming.emulation.retroarch.cores.nestopia` | `bool` | `false` | Install RetroArch's nestopia core. |
| `gaming.emulation.retroarch.cores.np2kai` | `bool` | `false` | Install RetroArch's np2kai core. |
| `gaming.emulation.retroarch.cores.nxengine` | `bool` | `false` | Install RetroArch's nxengine core. |
| `gaming.emulation.retroarch.cores.o2em` | `bool` | `false` | Install RetroArch's o2em core. |
| `gaming.emulation.retroarch.cores.opera` | `bool` | `false` | Install RetroArch's opera core. |
| `gaming.emulation.retroarch.cores.parallel-n64` | `bool` | `false` | Install RetroArch's parallel-n64 core. |
| `gaming.emulation.retroarch.cores.pcsx-rearmed` | `bool` | `false` | Install RetroArch's pcsx-rearmed core. |
| `gaming.emulation.retroarch.cores.pcsx2` | `bool` | `false` | Install RetroArch's pcsx2 core. |
| `gaming.emulation.retroarch.cores.pcsx_rearmed` | `bool` | `false` | Install RetroArch's pcsx_rearmed core. |
| `gaming.emulation.retroarch.cores.pd777` | `bool` | `false` | Install RetroArch's pd777 core. |
| `gaming.emulation.retroarch.cores.picodrive` | `bool` | `false` | Install RetroArch's picodrive core. |
| `gaming.emulation.retroarch.cores.play` | `bool` | `false` | Install RetroArch's play core. |
| `gaming.emulation.retroarch.cores.pokemini` | `bool` | `false` | Install RetroArch's pokemini core. |
| `gaming.emulation.retroarch.cores.ppsspp` | `bool` | `false` | Install RetroArch's ppsspp core. |
| `gaming.emulation.retroarch.cores.prboom` | `bool` | `false` | Install RetroArch's prboom core. |
| `gaming.emulation.retroarch.cores.prosystem` | `bool` | `false` | Install RetroArch's prosystem core. |
| `gaming.emulation.retroarch.cores.puae` | `bool` | `false` | Install RetroArch's puae core. |
| `gaming.emulation.retroarch.cores.puae2021` | `bool` | `false` | Install RetroArch's puae2021 core. |
| `gaming.emulation.retroarch.cores.quicknes` | `bool` | `false` | Install RetroArch's quicknes core. |
| `gaming.emulation.retroarch.cores.same_cdi` | `bool` | `false` | Install RetroArch's same_cdi core. |
| `gaming.emulation.retroarch.cores.sameboy` | `bool` | `false` | Install RetroArch's sameboy core. |
| `gaming.emulation.retroarch.cores.scummvm` | `bool` | `false` | Install RetroArch's scummvm core. |
| `gaming.emulation.retroarch.cores.smsplus-gx` | `bool` | `false` | Install RetroArch's smsplus-gx core. |
| `gaming.emulation.retroarch.cores.snes9x` | `bool` | `false` | Install RetroArch's snes9x core. |
| `gaming.emulation.retroarch.cores.snes9x2002` | `bool` | `false` | Install RetroArch's snes9x2002 core. |
| `gaming.emulation.retroarch.cores.snes9x2005` | `bool` | `false` | Install RetroArch's snes9x2005 core. |
| `gaming.emulation.retroarch.cores.snes9x2005-plus` | `bool` | `false` | Install RetroArch's snes9x2005-plus core. |
| `gaming.emulation.retroarch.cores.snes9x2010` | `bool` | `false` | Install RetroArch's snes9x2010 core. |
| `gaming.emulation.retroarch.cores.stella` | `bool` | `false` | Install RetroArch's stella core. |
| `gaming.emulation.retroarch.cores.stella2014` | `bool` | `false` | Install RetroArch's stella2014 core. |
| `gaming.emulation.retroarch.cores.swanstation` | `bool` | `false` | Install RetroArch's swanstation core. |
| `gaming.emulation.retroarch.cores.tgbdual` | `bool` | `false` | Install RetroArch's tgbdual core. |
| `gaming.emulation.retroarch.cores.theodore` | `bool` | `false` | Install RetroArch's theodore core. |
| `gaming.emulation.retroarch.cores.thepowdertoy` | `bool` | `false` | Install RetroArch's thepowdertoy core. |
| `gaming.emulation.retroarch.cores.tic80` | `bool` | `false` | Install RetroArch's tic80 core. |
| `gaming.emulation.retroarch.cores.twenty-fortyeight` | `bool` | `false` | Install RetroArch's twenty-fortyeight core. |
| `gaming.emulation.retroarch.cores.uzem` | `bool` | `false` | Install RetroArch's uzem core. |
| `gaming.emulation.retroarch.cores.vba-m` | `bool` | `false` | Install RetroArch's vba-m core. |
| `gaming.emulation.retroarch.cores.vba-next` | `bool` | `false` | Install RetroArch's vba-next core. |
| `gaming.emulation.retroarch.cores.vecx` | `bool` | `false` | Install RetroArch's vecx core. |
| `gaming.emulation.retroarch.cores.vice-x128` | `bool` | `false` | Install RetroArch's vice-x128 core. |
| `gaming.emulation.retroarch.cores.vice-x64` | `bool` | `false` | Install RetroArch's vice-x64 core. |
| `gaming.emulation.retroarch.cores.vice-x64dtv` | `bool` | `false` | Install RetroArch's vice-x64dtv core. |
| `gaming.emulation.retroarch.cores.vice-x64sc` | `bool` | `false` | Install RetroArch's vice-x64sc core. |
| `gaming.emulation.retroarch.cores.vice-xcbm2` | `bool` | `false` | Install RetroArch's vice-xcbm2 core. |
| `gaming.emulation.retroarch.cores.vice-xcbm5x0` | `bool` | `false` | Install RetroArch's vice-xcbm5x0 core. |
| `gaming.emulation.retroarch.cores.vice-xpet` | `bool` | `false` | Install RetroArch's vice-xpet core. |
| `gaming.emulation.retroarch.cores.vice-xplus4` | `bool` | `false` | Install RetroArch's vice-xplus4 core. |
| `gaming.emulation.retroarch.cores.vice-xscpu64` | `bool` | `false` | Install RetroArch's vice-xscpu64 core. |
| `gaming.emulation.retroarch.cores.vice-xvic` | `bool` | `false` | Install RetroArch's vice-xvic core. |
| `gaming.emulation.retroarch.cores.virtualjaguar` | `bool` | `false` | Install RetroArch's virtualjaguar core. |
| `gaming.emulation.retroarch.cores.yabause` | `bool` | `false` | Install RetroArch's yabause core. |
| `gaming.emulation.retroarch.enable` | `bool` | `false` | Install RetroArch even when no platform above uses a RetroArch core. |
| `gaming.emulation.retroarch.settings.audioDriver` | `enum` | `"pulse"` | How RetroArch sends sound to the system. |
| `gaming.emulation.retroarch.settings.audioMute` | `bool` | `false` | Start RetroArch with its sound muted. |
| `gaming.emulation.retroarch.settings.audioVolume` | `float` | `0.0` | RetroArch's own volume in decibels, from -80 (silent) to 12. |
| `gaming.emulation.retroarch.settings.autosaveInterval` | `int` | `10` | How often (in seconds) RetroArch saves in the background while you play. |
| `gaming.emulation.retroarch.settings.configSaveOnExit` | `bool` | `true` | Write RetroArch's own settings back to disk when it closes. |
| `gaming.emulation.retroarch.settings.frameDelayAuto` | `bool` | `false` | Run each frame as late as the spare time allows, so the input it reads is fresher. |
| `gaming.emulation.retroarch.settings.inputMaxUsers` | `int` | `8` | How many controllers RetroArch should accept at once. |
| `gaming.emulation.retroarch.settings.joypadDriver` | `enum` | `"udev"` | How RetroArch reads controllers. |
| `gaming.emulation.retroarch.settings.logVerbosity` | `bool` | `false` | Write detailed logs, useful when troubleshooting a game that will not start. |
| `gaming.emulation.retroarch.settings.maxSwapchainImages` | `intBetween` | `3` | How many frames the Vulkan driver may queue. |
| `gaming.emulation.retroarch.settings.menuDriver` | `enum` | `"ozone"` | The look of RetroArch's own menu. |
| `gaming.emulation.retroarch.settings.menuScaleFactor` | `float` | `1.0` | Scale RetroArch's menu up or down. |
| `gaming.emulation.retroarch.settings.menuShowCoreUpdater` | `bool` | `true` | Offer to download and update cores from inside RetroArch's menu. |
| `gaming.emulation.retroarch.settings.netplayNickname` | `str` | `""` | The name other players see when you play over the network. |
| `gaming.emulation.retroarch.settings.preemptiveFrames` | `bool` | `false` | Hide one frame of the game's built-in input delay by re-running a frame whenever a button changes. |
| `gaming.emulation.retroarch.settings.rewindEnable` | `bool` | `false` | Allow rewinding gameplay at any moment. |
| `gaming.emulation.retroarch.settings.savestateAutoIndex` | `bool` | `false` | Number each save state automatically instead of overwriting the current slot. |
| `gaming.emulation.retroarch.settings.shader` | `enum` | `"none"` | A filter for every game. |
| `gaming.emulation.retroarch.settings.threadedDataRunloop` | `bool` | `true` | Run the emulator core on its own thread. |
| `gaming.emulation.retroarch.settings.videoDriver` | `enum` | `"gl"` | How RetroArch draws the picture. |
| `gaming.emulation.retroarch.settings.videoFullscreen` | `bool` | `true` | Start games in full screen instead of in a window. |
| `gaming.emulation.retroarch.settings.videoSmooth` | `bool` | `false` | Blur the picture when scaling it to the screen. |
| `gaming.emulation.retroarch.settings.videoThreaded` | `bool` | `false` | Draw the picture on a second thread for smoother frame pacing, at the cost of a little input lag. |
| `gaming.emulation.retroarch.settings.videoVsync` | `bool` | `true` | Sync drawing to the monitor to avoid screen tearing. |

#### gaming.emulation.retroarchPackage

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.retroarchPackage` | `nullOr` | `null` | The configured RetroArch wrapper, shared with other modules so every core launch uses the same declarative autoconfig settings. |

#### gaming.emulation.rpcs3

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.rpcs3.settings.aspectRatio` | `enum` | `"16:9"` | The shape of the picture. |
| `gaming.emulation.rpcs3.settings.audioRenderer` | `enum` | `"Cubeb"` | How RPCS3 sends sound to the system. |
| `gaming.emulation.rpcs3.settings.frameLimit` | `enum` | `"Auto"` | Cap the frame rate. |
| `gaming.emulation.rpcs3.settings.fullscreen` | `bool` | `true` | Open games full screen instead of in a window. |
| `gaming.emulation.rpcs3.settings.msaa` | `enum` | `"Auto"` | Smooth jagged edges. |
| `gaming.emulation.rpcs3.settings.outputScaling` | `enum` | `"Bilinear"` | How the picture is scaled to the window. |
| `gaming.emulation.rpcs3.settings.ppuDecoder` | `enum` | `"Recompiler (LLVM)"` | How the main CPU is run. |
| `gaming.emulation.rpcs3.settings.renderer` | `enum` | `"Vulkan"` | How RPCS3 draws the picture. |
| `gaming.emulation.rpcs3.settings.resolution` | `enum` | `"1280x720"` | The output size. |
| `gaming.emulation.rpcs3.settings.resolutionScale` | `int` | `100` | Extra internal resolution on top of the output size. |
| `gaming.emulation.rpcs3.settings.spuBlockSize` | `enum` | `"Safe"` | Larger blocks are faster but can break audio in a few games. |
| `gaming.emulation.rpcs3.settings.spuDecoder` | `enum` | `"Recompiler (LLVM)"` | How the audio processor is run. |
| `gaming.emulation.rpcs3.settings.vsync` | `enum` | `"Disabled"` | How drawing syncs to the monitor. |

#### gaming.emulation.ryujinx

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.ryujinx.settings.audioVolume` | `float` | `1.0` | Ryujinx's own volume, from 0 (silent) to 1 (full). |
| `gaming.emulation.ryujinx.settings.dockedMode` | `bool` | `true` | Run as a TV-connected Switch for higher resolution, instead of handheld mode. |
| `gaming.emulation.ryujinx.settings.fsIntegrityChecks` | `bool` | `true` | Verify save files when loading. |
| `gaming.emulation.ryujinx.settings.graphicsBackend` | `enum` | `"Vulkan"` | How Ryujinx draws the picture. |
| `gaming.emulation.ryujinx.settings.ignoreControllerApplet` | `bool` | `false` | Skip the emulated Switch controller-setup screen some games open at boot (Tomodachi Life does). |
| `gaming.emulation.ryujinx.settings.maxAnisotropy` | `float` | `-1.0` | Sharpen receding textures. |
| `gaming.emulation.ryujinx.settings.memoryManagerMode` | `enum` | `"HostMappedUnsafe"` | How guest memory is mapped. |
| `gaming.emulation.ryujinx.settings.ptc` | `bool` | `true` | Pre-compile game code the first time it runs for smoother later sessions. |
| `gaming.emulation.ryujinx.settings.resScale` | `int` | `1` | Render scale. |
| `gaming.emulation.ryujinx.settings.resScaleCustom` | `float` | `1.0` | A finer resolution scale used when the one above is set to a custom value. |
| `gaming.emulation.ryujinx.settings.shaderCache` | `bool` | `true` | Keep compiled shaders on disk so later runs avoid stutter. |
| `gaming.emulation.ryujinx.settings.startFullscreen` | `bool` | `false` | Open games full screen instead of in a window. |
| `gaming.emulation.ryujinx.settings.timeZone` | `str` | `"UTC"` | Time zone the emulated Switch uses. |

#### gaming.emulation.saveDir

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.saveDir` | `str` | `"~/Games/Saves"` | One folder that holds every emulator's save data. |

#### gaming.emulation.splitScreen

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.splitScreen.enable` | `bool` | `false` | Whether to enable split-screen DS/3DS local multiplayer (one tiled emulator per Steam pad). |

#### gaming.emulation.switch2

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.emulation.switch2.enable` | `bool` | `false` | Whether to enable declarative Switch 2 emulators and Steam launchers. |
| `gaming.emulation.switch2.romDir` | `str` | `"/home/alex/Games/ROMs/Switch2"` | Folder containing your own dumped Switch 2 games. |

### gaming.extraPackages

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.extraPackages` | `listOf` | `[]` | Extra gaming programs to install, by package name. |

### gaming.frontend

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.frontend` | `enum` | `"none"` | An emulation front-end that organises and launches ROMs across multiple emulators. |

### gaming.gameLauncher

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.gameLauncher.enable` | `bool` | `false` | Whether to enable the Game Launcher (ROMs, Steam and desktop games, controller friendly). |
| `gaming.gameLauncher.quitOnLaunch` | `bool` | `false` | Whether to enable closing the launcher when a game starts (otherwise it stays open behind the game). |

### gaming.gamesDir

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.gamesDir` | `str` | `"~/Games"` | Where all your game files live. |

### gaming.gamesGui

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.gamesGui.armagetronad` | `bool` | `false` | Whether to enable armagetronad. |
| `gaming.gamesGui.endless-sky` | `bool` | `false` | Whether to enable endless-sky. |
| `gaming.gamesGui.extremetuxracer` | `bool` | `false` | Whether to enable extremetuxracer. |
| `gaming.gamesGui.freeciv` | `bool` | `false` | Whether to enable freeciv. |
| `gaming.gamesGui.frozen-bubble` | `bool` | `false` | Whether to enable frozen-bubble. |
| `gaming.gamesGui.hedgewars` | `bool` | `false` | Whether to enable hedgewars. |
| `gaming.gamesGui.luanti` | `bool` | `false` | Whether to enable luanti. |
| `gaming.gamesGui.mindustry` | `bool` | `false` | Whether to enable mindustry. |
| `gaming.gamesGui.naev` | `bool` | `false` | Whether to enable naev. |
| `gaming.gamesGui.openttd` | `bool` | `false` | Whether to enable openttd. |
| `gaming.gamesGui.osuLazer` | `bool` | `false` | Whether to enable osuLazer. |
| `gaming.gamesGui.pysolfc` | `bool` | `false` | Whether to enable pysolfc. |
| `gaming.gamesGui.supertux` | `bool` | `false` | Whether to enable supertux. |
| `gaming.gamesGui.supertuxkart` | `bool` | `false` | Whether to enable supertuxkart. |
| `gaming.gamesGui.teeworlds` | `bool` | `false` | Whether to enable teeworlds. |
| `gaming.gamesGui.veloren` | `bool` | `false` | Whether to enable veloren. |
| `gaming.gamesGui.warzone2100` | `bool` | `false` | Whether to enable warzone2100. |
| `gaming.gamesGui.wesnoth` | `bool` | `false` | Whether to enable wesnoth. |
| `gaming.gamesGui.xonotic` | `bool` | `false` | Whether to enable xonotic. |
| `gaming.gamesGui.zeroAD` | `bool` | `false` | Whether to enable zeroAD. |

### gaming.gamesPath

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.gamesPath` | `str` | `"/home/alex/Games"` | Absolute path of `gamesDir`. |

### gaming.gamesTui

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.gamesTui.angband` | `bool` | `false` | Whether to enable angband. |
| `gaming.gamesTui.bsdgames` | `bool` | `false` | Whether to enable bsdgames. |
| `gaming.gamesTui.crawl` | `bool` | `false` | Whether to enable crawl. |
| `gaming.gamesTui.frotz` | `bool` | `false` | Whether to enable frotz. |
| `gaming.gamesTui.greed` | `bool` | `false` | Whether to enable greed. |
| `gaming.gamesTui.moon-buggy` | `bool` | `false` | Whether to enable moon-buggy. |
| `gaming.gamesTui.nethack` | `bool` | `false` | Whether to enable nethack. |
| `gaming.gamesTui.robotfindskitten` | `bool` | `false` | Whether to enable robotfindskitten. |
| `gaming.gamesTui.vitetris` | `bool` | `false` | Whether to enable vitetris. |

### gaming.gamescope

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.gamescope` | `bool` | `false` | Whether to enable Gamescope. |

### gaming.heroic

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.heroic` | `bool` | `false` | Whether to enable Heroic Games Launcher (launcher for Epic, GOG and Amazon). |

### gaming.heroicDownloadLimit

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.heroicDownloadLimit` | `unsignedInt` | `50` | Heroic's maximum download speed in Mbit/s, so game installs leave room for everyone else on the network. |

### gaming.heroicEosOverlay

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.heroicEosOverlay` | `bool` | `true` | Whether to enable Epic's EOS overlay in every Heroic game (needed for Epic party and voice chat). |

### gaming.home

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.home.activation` | `attrsOf` | `{}` | Shell snippets run on each generation to merge settings into user config files. |
| `gaming.home.files` | `attrsOf` | `{}` | Files placed in the player's home directory, keyed by path relative to it. |

### gaming.itch

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.itch` | `bool` | `false` | Whether to enable itch.io (indie game store and launcher). |

### gaming.lutris

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.lutris` | `bool` | `false` | Whether to enable Lutris (launcher for GOG, Epic, Ubisoft and more). |

### gaming.mangohud

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.mangohud` | `bool` | `false` | Whether to enable MangoHud (FPS overlay). |

### gaming.palette

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.palette` | `attrsOf` | `{"accent":"cba6f7","brand":"89b4fa","crust":"11111b","mantle":"181825"…` | Colours for generated art (the Emulator Settings tile): role -> hex without '#'. |

### gaming.playTogether

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.playTogether.donorAppId` | `nullOr` | `null` | Steam appid of a game with Remote Play Together that ROM tiles start through, so Steam's own menu can invite friends. |
| `gaming.playTogether.donorInstallDir` | `str` | `"RetroArch"` | Folder under steamapps/common the donor installs into (Steam's own name for it), used when asking Steam to install it. |
| `gaming.playTogether.enable` | `bool` | `false` | Friends can join games through Steam Remote Play Together, ROM tiles and emulators included: with a stand-in Steam game set, from Steam's own Guide menu, otherwise via the play-tog… |

### gaming.prismLauncher

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.prismLauncher` | `bool` | `false` | Whether to enable Prism Launcher (Minecraft instance manager/launcher). |

### gaming.protontricks

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.protontricks` | `bool` | `false` | Whether to enable Protontricks. |

### gaming.protonup

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.protonup` | `bool` | `false` | Whether to enable ProtonUp-Qt (custom Proton). |

### gaming.remotePlay

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.remotePlay.enable` | `bool` | `false` | Lets you play this computer's Steam games on a phone, tablet, TV or laptop running the free Steam Link app. |

### gaming.secrets

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.secrets.retroachievementsPassword` | `str` | `""` | RetroAchievements.org password, used once per rebuild to fetch login tokens. |
| `gaming.secrets.retroachievementsUsername` | `str` | `""` | RetroAchievements.org username; empty: emulators are not logged in. |
| `gaming.secrets.steamgriddbApiKey` | `str` | `""` | SteamGridDB API key (steamgriddb.com, Preferences > API). |

### gaming.settingsApp

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.settingsApp.enable` | `bool` | `false` | A fullscreen, controller-friendly window for the emulators' graphics and performance settings and the mod manager, also as a tile in Steam Big Picture. |
| `gaming.settingsApp.overridesFile` | `str` | `""` | The setup's game-settings.json, set by game-settings-overrides.nix; where the app saves. |
| `gaming.settingsApp.rebuildCommand` | `str` | `"/nix/store/jp0b8wa20hg6abj54h3gm7v50m99paqn-game-settings-rebuild"` | Starts the rebuild after the app saved: prints `log: <file>` and returns at once; the log ends with `=== REBUILD OK ===` or `=== REBUILD FAILED <n> ===`. |
| `gaming.settingsApp.tileArt` | `str` | `"/nix/store/y9nqf6657ygfqpnmxgr8an2vlgym674v-game-settings-tile-art"` | The folder with the tile's art, for gaming.bigpicture.steamShortcuts.apps.<title>.art. |

### gaming.steam

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.steam` | `bool` | `true` | Whether to enable Steam (Valve's store and launcher). |

### gaming.terminal

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.terminal` | `enum` | `"kitty"` | Terminal the terminal-based game launchers open in. |

### gaming.user

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.user` | `str` | `<none>` | The account that plays. |

### gaming.vkbasalt

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.vkbasalt` | `bool` | `false` | Whether to enable vkBasalt (post-processing). |

### gaming.voiceChat

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.voiceChat.debugPort` | `unsignedInt16` | `9231` | Local port couch-voice uses to talk to the background Element. |
| `gaming.voiceChat.enable` | `bool` | `false` | Whether to enable voice chat in Matrix rooms from Big Picture (Element in the background, a Quick Access panel). |
| `gaming.voiceChat.package` | `package` | `"/nix/store/a68fpp036rfqmihvyrph35799i9xh630-element-desktop-1.12.36"` | The Element Desktop to run. |

### gaming.wiimote

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.wiimote.enable` | `bool` | `false` | Whether to enable controlling the mouse pointer with a Wii Remote and sensor bar. |
| `gaming.wiimote.pad.enable` | `bool` | `false` | Each paired Wii Remote (with Nunchuk or Classic Controller) works as a pad in Steam Big Picture and games, one player per remote. |
| `gaming.wiimote.sensorBarPosition` | `enum` | `"top"` | Where the sensor bar sits relative to the screen -- the same coarse calibration choice the Wii's own system settings offer, used to correct the pointer's vertical reading. |

### gaming.windowManager

| Option | Type | Default | What it does |
|---|---|---|---|
| `gaming.windowManager` | `str` | `"none"` | The window manager the session runs, if one: "openbox" and other X11 window managers, or "mango" (Wayland). |

## Related docs

- [Getting started](getting-started.md) — a minimal config to copy.
- [Repository structure](structure.md) — where each option is declared.
- [Install without flakes](install-without-flakes.md) — the same options, no flake input.
