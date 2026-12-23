# modules/emulation/platforms.nix
# Pure data: every emulation platform, its ROM folder and its emulator
# choices (a RetroArch core or a standalone package) — plus the helper that
# resolves a platform's *configured* choice to one of those entries. Shared between
# modules/emulation/emulation.nix (which turns a choice into an installed package),
# modules/bigpicture/emulator-launch.nix (which turns the exact same choice
# into a runnable launch command), so neither can drift on what e.g.
# "N64 -> Gopher64" actually means. Extracted out of emulation.nix's own
# `let` block, which used to keep
# all of this private to itself.
{ lib, pkgs }:

let
  # Azahar with Steam's in-game overlay (tiles set the switches, see
  # gaming/bigpicture/emulator-launch.nix): the overlay only tracks windows made
  # by Xlib's XCreateWindow and sizes itself from the first frame, so Azahar's
  # Qt (xcb) window never got it, or got it without the controller.
  azaharOverlay = pkgs.azahar.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ../../packages/azahar/skip-device-query.patch # AZAHAR_SKIP_DEVICE_QUERY
      ../../packages/azahar/steam-overlay-render-window.patch # AZAHAR_XLIB_RENDER_WINDOW, AZAHAR_FULL_SIZE_FIRST_FRAME
    ];
  });
  # Ryubing Canary (built from source in packages/ryubing-canary) with a
  # --mii-editor entry point (packages/ryubing/mii-editor-cli-canary.patch):
  # stable 1.3.3 crashes Tomodachi Life: Living the Dream in the audio renderer
  # (ArgumentOutOfRangeException in GenerateEffect/Biquad filter); Canary fixes
  # it. Miitopia/Tomodachi Life also ask the emulator for the Mii Editor applet
  # mid-game, which Ryujinx stubs out, so "Create a Mii" crashes there. The flag
  # opens the same standalone applet as File > Open Applet, reachable from Big
  # Picture.
  ryubingCanary = pkgs.callPackage ../../packages/ryubing-canary/package.nix { };
  ryubingMii = pkgs.primeOffload (
    (ryubingCanary.unwrapped or ryubingCanary).overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ../../packages/ryubing/mii-editor-cli-canary.patch ];
    })
  );
  # A standalone emulator (installed directly).
  emu = name: pkg: {
    inherit name pkg;
    retroarch = false;
  };

  # Dolphin with its NoGUI front end as well (upstream builds it only on
  # request). Big Picture tiles start dolphin-emu-nogui: a plain X11 window,
  # so the Steam overlay gets the controller while it is open. Under the Qt
  # front end it saw only the Guide button and Dolphin kept every other
  # press (Qt reads input through XInput2). The Qt dolphin-emu stays for
  # configuring Dolphin.
  dolphinPkg = pkgs.dolphin-emu.overrideAttrs (old: {
    cmakeFlags = (old.cmakeFlags or [ ]) ++ [ (lib.cmakeBool "ENABLE_NOGUI" true) ];
  });
  # A RetroArch libretro core (installs RetroArch with that core). coreName is
  # the attr in pkgs.libretro (e.g. "melonds", "snes9x").
  ra = name: coreName: {
    name = "RetroArch (${name})";
    pkg = null;
    retroarch = true;
    core = coreName;
  };

  # nixpkgs' gopher64 build only ships a .desktop/icon in its Darwin
  # installPhase (pkgs/by-name/go/gopher64/package.nix) -- on Linux it's a
  # bare binary, so KDE's app menu has nothing to index even once it's in
  # environment.systemPackages. Layer a desktop entry + the icon upstream
  # already bundles (Cargo.toml's `icon` list) on top of the already-built
  # binary via symlinkJoin, so this doesn't force a rebuild of the package
  # itself (which compiles Skia from source and is expensive).
  gopher64Icon = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/gopher64/gopher64/v${pkgs.gopher64.version}/data/icon/gopher64_256x256.png";
    hash = "sha256-iGxjVC0poggE3ow1VamrstrGNbVbUh7P+wZ+xIR4DWc=";
  };

  gopher64Pkg = pkgs.symlinkJoin {
    name = "gopher64-with-desktop-${pkgs.gopher64.version}";
    paths = [ pkgs.gopher64 ];
    postBuild = ''
      install -Dm444 ${
        pkgs.makeDesktopItem {
          name = "io.github.gopher64.gopher64";
          desktopName = "Gopher64";
          comment = "Nintendo 64 emulator";
          exec = "gopher64 %f";
          icon = "io.github.gopher64.gopher64";
          categories = [
            "Game"
            "Emulator"
          ];
        }
      }/share/applications/*.desktop -t $out/share/applications
      install -Dm444 ${gopher64Icon} $out/share/icons/hicolor/256x256/apps/io.github.gopher64.gopher64.png
    '';
  };
in
rec {
  inherit emu ra;

  bundleLabels = {
    nintendo = "Nintendo";
    sony = "Sony";
    sega = "Sega";
    arcade = "Arcade";
    retro = "Retro";
    computers = "Computers";
  };

  # platform -> { label, bundle, dir, emulators = [ { name, pkg, retroarch } ], extensions }
  # extensions: the file types each platform's ROMs come in, for tools outside
  # this flake that sort files into platform folders; nothing here reads it.
  platforms = {
    # ── Nintendo ──────────────────────────────────────────────
    nes = {
      label = "NES";
      bundle = "nintendo";
      dir = "NES";
      extensions = [
        ".nes"
        ".unf"
        ".unif"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Mesen" "mesen")
        (emu "FCEUX" pkgs.fceux)
        (emu "Mesen" pkgs.mesen)
      ];
    };
    snes = {
      label = "SNES";
      bundle = "nintendo";
      dir = "SNES";
      extensions = [
        ".sfc"
        ".smc"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Snes9x" "snes9x")
        (emu "snes9x" pkgs.snes9x)
        (emu "snes9x-gtk" pkgs.snes9x-gtk)
        (emu "higan" pkgs.higan)
      ];
    };
    n64 = {
      label = "Nintendo 64";
      bundle = "nintendo";
      dir = "N64";
      extensions = [
        ".n64"
        ".z64"
        ".v64"
        ".zip"
      ];
      emulators = [
        (ra "Mupen64Plus-Next" "mupen64plus")
        (emu "Mupen64Plus" pkgs.mupen64plus)
        (emu "simple64" pkgs.simple64)
        (emu "Gopher64" gopher64Pkg)
        (emu "ares" pkgs.ares)
      ];
    };
    gc = {
      label = "GameCube";
      bundle = "nintendo";
      dir = "GameCube";
      extensions = [
        ".iso"
        ".rvz"
        ".gcz"
        ".ciso"
      ];
      emulators = [ (emu "Dolphin" dolphinPkg) ];
    };
    wii = {
      label = "Wii";
      bundle = "nintendo";
      dir = "Wii";
      extensions = [
        ".iso"
        ".rvz"
        ".wbfs"
        ".wad"
      ];
      emulators = [ (emu "Dolphin" dolphinPkg) ];
    };
    wiiu = {
      label = "Wii U";
      bundle = "nintendo";
      dir = "WiiU";
      extensions = [
        ".rpx"
        ".wua"
        ".wud"
        ".wux"
      ];
      emulators = [ (emu "Cemu" pkgs.cemu) ];
    };
    switch = {
      label = "Switch";
      bundle = "nintendo";
      dir = "Switch";
      extensions = [
        ".nsp"
        ".xci"
        ".nca"
      ];
      emulators = [ (emu "Ryujinx" ryubingMii) ];
    };
    gb = {
      label = "Game Boy";
      bundle = "nintendo";
      dir = "GB";
      extensions = [
        ".gb"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Gambatte" "gambatte")
        (emu "SameBoy" pkgs.sameboy)
      ];
    };
    gbc = {
      label = "Game Boy Color";
      bundle = "nintendo";
      dir = "GBC";
      extensions = [
        ".gbc"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Gambatte" "gambatte")
        (emu "SameBoy" pkgs.sameboy)
      ];
    };
    gba = {
      label = "Game Boy Advance";
      bundle = "nintendo";
      dir = "GBA";
      extensions = [
        ".gba"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "mGBA" "mgba")
        (emu "mGBA" pkgs.mgba)
      ];
    };
    nds = {
      label = "Nintendo DS";
      bundle = "nintendo";
      dir = "NDS";
      extensions = [
        ".nds"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "melonDS" "melonds")
        (ra "DeSmuME" "desmume")
        (emu "melonDS" pkgs.melonds)
        (emu "DeSmuME" pkgs.desmume)
      ];
    };
    n3ds = {
      label = "Nintendo 3DS";
      bundle = "nintendo";
      dir = "3DS";
      extensions = [
        ".3ds"
        ".cia"
        ".cci"
      ];
      emulators = [ (emu "Azahar" azaharOverlay) ];
    };

    # ── Sony ──────────────────────────────────────────────────
    ps1 = {
      label = "PlayStation";
      bundle = "sony";
      dir = "PS1";
      extensions = [
        ".cue"
        ".bin"
        ".img"
        ".chd"
        ".pbp"
        ".zip"
      ];
      emulators = [
        (ra "SwanStation" "swanstation")
        (emu "DuckStation" pkgs.duckstation)
        (emu "Mednafen" pkgs.mednafen)
      ];
    };
    ps2 = {
      label = "PlayStation 2";
      bundle = "sony";
      dir = "PS2";
      extensions = [
        ".iso"
        ".chd"
        ".cso"
      ];
      emulators = [ (emu "PCSX2" pkgs.pcsx2) ];
    };
    ps3 = {
      label = "PlayStation 3";
      bundle = "sony";
      dir = "PS3";
      extensions = [
        ".iso"
        ".pkg"
      ];
      emulators = [ (emu "RPCS3" pkgs.rpcs3) ];
    };
    psp = {
      label = "PSP";
      bundle = "sony";
      dir = "PSP";
      extensions = [
        ".iso"
        ".cso"
        ".chd"
        ".pbp"
      ];
      emulators = [ (emu "PPSSPP" pkgs.ppsspp) ];
    };
    vita = {
      label = "PS Vita";
      bundle = "sony";
      dir = "Vita";
      extensions = [
        ".vpk"
      ];
      emulators = [ (emu "Vita3K" pkgs.vita3k) ];
    };

    # ── Sega ───────────────────────────────────────────────────
    mastersystem = {
      label = "Master System";
      bundle = "sega";
      dir = "MasterSystem";
      extensions = [
        ".sms"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Genesis Plus GX" "genesis-plus-gx")
        (emu "Mednafen" pkgs.mednafen)
      ];
    };
    genesis = {
      label = "Genesis / Mega Drive";
      bundle = "sega";
      dir = "Genesis";
      extensions = [
        ".md"
        ".gen"
        ".bin"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Genesis Plus GX" "genesis-plus-gx")
        (emu "BlastEm" pkgs.blastem)
      ];
    };
    gamegear = {
      label = "Game Gear";
      bundle = "sega";
      dir = "GameGear";
      extensions = [
        ".gg"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Genesis Plus GX" "genesis-plus-gx")
        (emu "Mednafen" pkgs.mednafen)
      ];
    };
    saturn = {
      label = "Saturn";
      bundle = "sega";
      dir = "Saturn";
      extensions = [
        ".cue"
        ".bin"
        ".chd"
        ".iso"
      ];
      emulators = [
        (ra "Beetle Saturn" "beetle-saturn")
        (emu "Mednafen" pkgs.mednafen)
        (emu "Yabause" pkgs.yabause)
      ];
    };
    dreamcast = {
      label = "Dreamcast";
      bundle = "sega";
      dir = "Dreamcast";
      extensions = [
        ".gdi"
        ".cdi"
        ".chd"
      ];
      emulators = [ (emu "Flycast" pkgs.flycast) ];
    };

    # ── Arcade ─────────────────────────────────────────────────
    arcade = {
      label = "Arcade (MAME)";
      bundle = "arcade";
      dir = "Arcade";
      extensions = [
        ".zip"
        ".7z"
      ];
      emulators = [
        (emu "MAME" pkgs.mame)
        (ra "MAME" "mame")
      ];
    };
    neogeo = {
      label = "Neo Geo";
      bundle = "arcade";
      dir = "NeoGeo";
      extensions = [
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "FinalBurn Neo" "fbneo")
        (emu "MAME" pkgs.mame)
      ];
    };

    # ── Retro ──────────────────────────────────────────────────
    atari2600 = {
      label = "Atari 2600";
      bundle = "retro";
      dir = "Atari2600";
      extensions = [
        ".a26"
        ".bin"
        ".zip"
      ];
      emulators = [
        (ra "Stella" "stella")
        (emu "Stella" pkgs.stella)
      ];
    };
    atari7800 = {
      label = "Atari 7800";
      bundle = "retro";
      dir = "Atari7800";
      extensions = [
        ".a78"
        ".bin"
        ".zip"
      ];
      emulators = [ (emu "ares" pkgs.ares) ];
    };
    tg16 = {
      label = "TurboGrafx-16 / PC Engine";
      bundle = "retro";
      dir = "TurboGrafx16";
      extensions = [
        ".pce"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Beetle PCE" "beetle-pce")
        (emu "Mednafen" pkgs.mednafen)
      ];
    };
    ngpc = {
      label = "Neo Geo Pocket";
      bundle = "retro";
      dir = "NeoGeoPocket";
      extensions = [
        ".ngc"
        ".ngp"
        ".zip"
      ];
      emulators = [
        (emu "Mednafen" pkgs.mednafen)
        (emu "ares" pkgs.ares)
      ];
    };
    wonderswan = {
      label = "WonderSwan";
      bundle = "retro";
      dir = "WonderSwan";
      extensions = [
        ".ws"
        ".wsc"
        ".zip"
      ];
      emulators = [
        (emu "Mednafen" pkgs.mednafen)
        (emu "ares" pkgs.ares)
      ];
    };
    virtualboy = {
      label = "Virtual Boy";
      bundle = "retro";
      dir = "VirtualBoy";
      extensions = [
        ".vb"
        ".zip"
        ".7z"
      ];
      emulators = [
        (ra "Beetle VB" "beetle-vb")
        (emu "Mednafen" pkgs.mednafen)
      ];
    };

    # ── Computers ──────────────────────────────────────────────
    msx = {
      label = "MSX";
      bundle = "computers";
      dir = "MSX";
      extensions = [
        ".rom"
        ".dsk"
        ".cas"
        ".zip"
      ];
      emulators = [ (emu "openMSX" pkgs.openmsx) ];
    };
    c64 = {
      label = "Commodore 64";
      bundle = "computers";
      dir = "C64";
      extensions = [
        ".d64"
        ".t64"
        ".crt"
        ".zip"
      ];
      emulators = [ (emu "VICE" pkgs.vice) ];
    };
    amiga = {
      label = "Amiga";
      bundle = "computers";
      dir = "Amiga";
      extensions = [
        ".adf"
        ".ipf"
        ".lha"
        ".zip"
      ];
      emulators = [ (emu "amiberry" pkgs.amiberry) ];
    };
    atarist = {
      label = "Atari ST";
      bundle = "computers";
      dir = "AtariST";
      extensions = [
        ".st"
        ".stx"
        ".msa"
        ".zip"
      ];
      emulators = [ (emu "Hatari" pkgs.hatari) ];
    };
    dos = {
      label = "DOS";
      bundle = "computers";
      dir = "DOS";
      extensions = [
        ".exe"
        ".com"
        ".bat"
        ".conf"
        ".zip"
      ];
      emulators = [
        (emu "DOSBox" pkgs.dosbox)
        (emu "DOSBox Staging" pkgs.dosbox-staging)
      ];
    };
    scummvm = {
      label = "ScummVM";
      bundle = "computers";
      dir = "ScummVM";
      extensions = [
        ".scummvm"
      ];
      emulators = [ (emu "ScummVM" pkgs.scummvm) ];
    };
  };

  # Resolve platform `key`'s *configured* choice (platformsCfg is
  # config.gaming.emulation.platforms: {${key} = {enable, emulator?};}) to one
  # of platforms.${key}.emulators — falling back to the single entry when a
  # platform only has one choice (no `emulator` option exists for those, same
  # as emulation.nix's own option declaration below).
  selectedEntryFor =
    platformsCfg: key:
    let
      emus = platforms.${key}.emulators;
      selName =
        if builtins.length emus > 1 then platformsCfg.${key}.emulator else (builtins.head emus).name;
    in
    lib.findFirst (x: x.name == selName) (builtins.head emus) emus;
}
