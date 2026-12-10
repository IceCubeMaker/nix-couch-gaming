# modules/bigpicture/emulator-launch.nix
#
# Turns gaming.emulation's *per-platform emulator choice* into something
# actually launchable from Big Picture's TUI. `bigpicture-retroarch` is the
# exact binary name lua/bigpicture-tui-launch.lua already shells out
# to (see its M.launch/M.command_for) -- it just never existed as an
# installed package before this; nothing on the Lua side needed to change.
# `bigpicture-emulator-info` answers "is this platform's emulator RetroArch,
# and which core" for the netplay prompt (gaming.bigpicture.sections.netplay),
# derived from the exact same resolved choice, so the two can never disagree
# about which platforms support netplay. `bigpicture-track` (the loading-
# screen watcher, scripts/lua/bigpicture-tui-track.lua) is packaged here too,
# next to the thing it watches.
#
# Deliberately generic: nothing here reads *which setup* turned
# gaming.bigpicture on. It reads gaming.emulation.platforms exactly the way
# modules/emulation/emulation.nix itself does (through the shared
# gaming/emulation/platforms.nix), so any host with both modules enabled gets a
# working ROM launcher -- not just the `bigpicture` setup specifically.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf;
  cfg = config.gaming.bigpicture;
  ecfg = config.gaming.emulation;

  platformData = import ../emulation/platforms.nix { inherit lib pkgs; };
  inherit (platformData) platforms selectedEntryFor;

  luaDir = ../../lua;

  # gopher64-fill <pid>: wait for that process's window and spread it over
  # the screen, its frame pushed off the top-left edge (openbox ignores
  # Motif "no decorations" once a window is mapped). One pixel short of the
  # screen's height: a window covering the screen exactly makes the NVIDIA
  # driver switch to direct presentation, which is the path that fails.
  gopher64Fill = pkgs.writeShellScript "gopher64-fill" ''
    export PATH=${pkgs.coreutils}/bin:$PATH # a Steam tile's PATH is minimal
    xdotool=${pkgs.xdotool}/bin/xdotool
    pid=$1
    for _ in $(seq 1 60); do
      wid=$($xdotool search --onlyvisible --pid "$pid" 2>/dev/null | tail -1)
      [ -n "$wid" ] && break
      kill -0 "$pid" 2>/dev/null || exit 0
      sleep 0.5
    done
    [ -n "$wid" ] || exit 0
    read -r w h < <($xdotool getdisplaygeometry)
    $xdotool windowsize "$wid" "$w" "$((h - 1))"
    sleep 0.3
    # _NET_FRAME_EXTENTS = left, right, top, bottom
    ext=$(${pkgs.xprop}/bin/xprop -id "$wid" _NET_FRAME_EXTENTS | ${pkgs.gnused}/bin/sed -n 's/.*= //p' | tr -d ' ')
    IFS=, read -r left _ top _ <<< "''${ext:-0,0,0,0}"
    $xdotool windowmove "$wid" "$((-left))" "$((-top))" windowactivate "$wid"
  '';

  # ryujinx-fullscreen-guard <pid>: keeps that Ryujinx's game window
  # fullscreen. Ryujinx leaves fullscreen on hard-coded keys (Escape, F11,
  # Alt+Enter) that a pad's keyboard mapping can send by accident, and on a TV
  # there is no mouse to get back. Two windowed checks in a row (not one, so
  # Ryujinx's own start-up toggle isn't fought) send F11, which is what worked
  # by hand; xdotool windowstate alone doesn't change Avalonia's own state.
  ryujinxFullscreenGuard = pkgs.writeShellScript "ryujinx-fullscreen-guard" ''
    export PATH=${pkgs.coreutils}/bin:$PATH # a Steam tile's PATH is minimal
    xdotool=${pkgs.xdotool}/bin/xdotool
    pid=$1 misses=0
    [ -n "''${DISPLAY:-}" ] && [ -z "''${WAYLAND_DISPLAY:-}" ] || exit 0
    sleep 10
    while kill -0 "$pid" 2>/dev/null; do
      sleep 1
      # The game window: its title names the game, "Ryujinx <ver> - <game> ...".
      wid=""
      for w in $($xdotool search --onlyvisible --pid "$pid" 2>/dev/null); do
        case "$($xdotool getwindowname "$w" 2>/dev/null)" in Ryujinx*" - "*) wid=$w ;; esac
      done
      [ -n "$wid" ] || { misses=0; continue; }
      case "$(${pkgs.xprop}/bin/xprop -id "$wid" _NET_WM_STATE 2>/dev/null)" in
        *_NET_WM_STATE_FULLSCREEN*) misses=0; continue ;;
      esac
      misses=$((misses + 1))
      [ "$misses" -ge 2 ] || continue
      $xdotool windowfocus --sync "$wid" windowraise "$wid" 2>/dev/null
      $xdotool key --window "$wid" F11
      misses=0
      sleep 3
    done
  '';

  # Runs on every ROM launch, before the emulator is exec'd. python-evdev lets
  # it see whatever pads are actually connected (and how many), instead of a
  # hard-coded controller name.
  prepPython = pkgs.python3.withPackages (ps: [ ps.evdev ]);
  controllerPrep = "${pkgs.writeShellScriptBin "bigpicture-controller-prep" ''
    exec ${prepPython}/bin/python3 ${../../scripts/bigpicture-controller-prep.py}
  ''}/bin/bigpicture-controller-prep";

  enabledKeys = builtins.filter (k: ecfg.platforms.${k}.enable) (builtins.attrNames platforms);

  coreSo = core: "${pkgs.libretro.${core}}/lib/retroarch/cores/${core}_libretro.so";

  # Use the RetroArch wrapper built by gaming.emulation: it owns autodetect,
  # the udev joypad driver and the autoconfig profile DB, so any connected pad
  # is mapped automatically. Falling back to stock RetroArch is only for hosts
  # with no core installed (which cannot reach this branch anyway).
  retroarchBin =
    if (ecfg.retroarchPackage or null) != null then
      "${ecfg.retroarchPackage}/bin/retroarch"
    else
      "${pkgs.retroarch}/bin/retroarch";

  # RetroArch invocation, shared by the plain-launch and netplay-host/join
  # branches: $RESUME_CFG/$NETPLAY_ARGS are set (or left empty) by
  # bigpicture-retroarch's own body per branch, same --appendconfig
  # technique the archived legacy wrapper used for resume-from-save-state.
  retroarchInvocation =
    core: ''exec ${retroarchBin} $RESUME_CFG $NETPLAY_ARGS -L ${coreSo core} "$ROM"'';

  # Standalone emulator invocations, keyed by the *emulator entry's name*
  # (exactly as `emu "X" pkg` spells it in gaming/emulation/platforms.nix) rather
  # than by platform, since the same emulator name can back more than one
  # platform (Dolphin backs both gc and wii) and should launch identically
  # either way. Binary names came from each package's own `meta.mainProgram`
  # in this flake's nixpkgs input (queried directly, not guessed); where
  # that was unset upstream the binary name is a best guess from the
  # package's pname, flagged below -- this session has no way to actually
  # launch these and check. Fullscreen flags for Dolphin/Cemu/Azahar/Ryujinx
  # are ported as-is from the archived legacy wrapper
  # (archive/legacy/modules/tools/bigpicture/wrappers-core.nix), which had
  # already worked them out; the rest are new (that wrapper fell through
  # every other system to a dynamically-installed RetroArch core instead of
  # a real standalone launch).
  standaloneInvocations = {
    # dolphin-emu-nogui (built in by gaming/emulation/platforms.nix): a plain
    # X11 window, where the Steam overlay gets the controller while it is open
    # (under the Qt front end Dolphin kept every press but Guide). Its window
    # takes RenderWindowWidth/Height, so it opens at the desktop's size: the
    # overlay is created at the size of the first frame and never resizes.
    # The size is read at launch, as the desktop is 4K or 1080p depending on
    # which screens are connected.
    Dolphin =
      pkg:
      ''exec ${pkg}/bin/dolphin-emu-nogui -p x11 -e "$ROM" -C Dolphin.Display.Fullscreen=True -C Dolphin.Display.RenderWindowXPos=0 -C Dolphin.Display.RenderWindowYPos=0 $(${pkgs.xrandr}/bin/xrandr --current 2>/dev/null | ${pkgs.gawk}/bin/awk '/^Screen [0-9]+:/ { for (i = 1; i < NF; i++) if ($i == "current") { w = $(i+1); h = $(i+3); sub(",", "", h); print "-C Dolphin.Display.RenderWindowWidth=" w " -C Dolphin.Display.RenderWindowHeight=" h; exit } }')'';
    Cemu = pkg: ''exec ${pkg}/bin/cemu -f -g "$ROM"'';
    # The AZAHAR_* switches (patches in gaming/emulation/platforms.nix) give
    # Steam's in-game overlay a window it can draw over and take the pad in.
    Azahar =
      pkg:
      ''exec env QT_QPA_PLATFORM='xcb;wayland' AZAHAR_XLIB_RENDER_WINDOW=1 AZAHAR_FULL_SIZE_FIRST_FRAME=1 AZAHAR_SKIP_DEVICE_QUERY=1 ${pkg}/bin/azahar -f "$ROM"'';
    # no confirmed CLI fullscreen flag for this fork -- same caveat the
    # legacy wrapper already noted; fullscreen-on-launch is a persistent
    # Ryujinx GUI setting instead
    # PIPEWIRE_LATENCY: Ryujinx's SDL3 stream asks for 240/48000, which
    # PipeWire rounds down to a 128-sample quantum (2.7 ms); every emulator
    # hiccup then underran and the sound stuttered (Tomodachi Life). The env
    # var overrides the stream's node.latency.
    # Single-player titles get only Player1: controller-prep connects all four
    # Steam slots, present or not, and Tomodachi Life (010051F0207B2000) then
    # reopens the controller-support applet ~8 times a second, which stutters
    # the sound and ends in a freeze at the keyboard applet.
    Ryujinx = pkg: ''
      export PIPEWIRE_LATENCY=1024/48000
      case "$ROM" in
        *"[010051F0207B2000]"*)
          cfg="$HOME/.config/Ryujinx/Config.json"
          ${pkgs.jq}/bin/jq '.input_config |= map(select(.player_index == "Player1"))' "$cfg" > "$cfg.tmp" \
            && mv "$cfg.tmp" "$cfg" ;;
      esac
      ${ryujinxFullscreenGuard} $$ &
      exec ${pkg}/bin/Ryujinx "$ROM"'';

    PCSX2 = pkg: ''exec ${pkg}/bin/pcsx2-qt -fullscreen "$ROM"'';
    PPSSPP = pkg: ''exec ${pkg}/bin/ppsspp --fullscreen "$ROM"'';
    RPCS3 = pkg: ''exec ${pkg}/bin/rpcs3 --fullscreen "$ROM"'';
    Vita3K = pkg: ''exec ${pkg}/bin/vita3k -r "$ROM"'';
    # MAME's own CLI takes a romset *name* (as configured in its own ROM
    # path search), not a file path -- a real MAME launch needs its ROM
    # library pointed at $ROM's directory first, which is out of scope
    # here; this at least gets it running rather than erroring outright.
    MAME = pkg: ''exec ${pkg}/bin/mame "$ROM"'';
    Flycast = pkg: ''exec ${pkg}/bin/flycast -config window:fullscreen=yes "$ROM"'';
    BlastEm = pkg: ''exec ${pkg}/bin/blastem -f "$ROM"'';
    # no native fullscreen flag -- relies on the compositor/window rules
    Mednafen = pkg: ''exec ${pkg}/bin/mednafen "$ROM"'';
    Yabause = pkg: ''exec ${pkg}/bin/yabause -f -i "$ROM"'';
    ares = pkg: ''exec ${pkg}/bin/ares --fullscreen "$ROM"'';
    openMSX = pkg: ''exec ${pkg}/bin/openmsx "$ROM"'';
    amiberry = pkg: ''exec ${pkg}/bin/amiberry "$ROM"'';
    DOSBox = pkg: ''exec ${pkg}/bin/dosbox "$ROM"'';
    # meta.mainProgram unset upstream -- binary name guessed from pname
    "DOSBox Staging" = pkg: ''exec ${pkg}/bin/dosbox-staging "$ROM"'';
    ScummVM = pkg: ''exec ${pkg}/bin/scummvm "$ROM"'';
    Stella = pkg: ''exec ${pkg}/bin/stella -fullscreen 1 "$ROM"'';
    # VICE ships one binary per emulated machine (x64sc = C64); meta.mainProgram
    # unset upstream -- this is the only choice that maps to a platform here
    VICE = pkg: ''exec ${pkg}/bin/x64sc -fullscreen "$ROM"'';
    higan = pkg: ''exec ${pkg}/bin/higan "$ROM"''; # meta.mainProgram unset upstream -- guessed
    DeSmuME = pkg: ''exec ${pkg}/bin/desmume "$ROM"''; # meta.mainProgram unset upstream -- guessed
    Hatari = pkg: ''exec ${pkg}/bin/hatari "$ROM"''; # meta.mainProgram unset upstream -- guessed
    melonDS = pkg: ''exec ${pkg}/bin/melonDS "$ROM"'';
    SameBoy = pkg: ''exec ${pkg}/bin/sameboy "$ROM"'';
    mGBA = pkg: ''exec ${pkg}/bin/mgba "$ROM"'';
    FCEUX = pkg: ''exec ${pkg}/bin/fceux "$ROM"'';
    Mesen = pkg: ''exec ${pkg}/bin/Mesen "$ROM"'';
    snes9x = pkg: ''exec ${pkg}/bin/snes9x -fullscreen "$ROM"'';
    "snes9x-gtk" = pkg: ''exec ${pkg}/bin/snes9x -fullscreen "$ROM"'';
    # Fullscreen Gopher64 on X11 (NVIDIA, ChillPuter) shows only black:
    # vkQueuePresentKHR fails for a fullscreen window -- its own fullscreen
    # and the window manager's alike -- while a plain window renders, at 4K
    # too. So on X11 it starts windowed and gopher64-fill spreads the window
    # over the screen. Needs the setting
    # gaming.emulation.gopher64.settings.fullscreen off, or Gopher64 goes
    # fullscreen on its own. exec keeps this pid for launch.pid.
    # SDL_AUDIO_DRIVER: SDL3 otherwise talks to PipeWire natively, and that
    # stream carries no application.process.id (only its client does), so
    # Steam Remote Play, which records the game's own stream by pid, sent
    # guests silence. Through SDL's PulseAudio backend the stream has it.
    Gopher64 = pkg: ''
      export SDL_AUDIO_DRIVER=pulseaudio
      if [ -n "''${DISPLAY:-}" ] && [ -z "''${WAYLAND_DISPLAY:-}" ]; then
        ${gopher64Fill} $$ &
        exec ${pkg}/bin/gopher64 "$ROM"
      fi
      exec ${pkg}/bin/gopher64 --fullscreen "$ROM"'';
    simple64 = pkg: ''exec ${pkg}/bin/simple64-gui "$ROM"'';
    Mupen64Plus = pkg: ''exec ${pkg}/bin/mupen64plus --fullscreen "$ROM"'';
  };

  invocationFor =
    entry:
    if entry.retroarch or false then
      retroarchInvocation entry.core
    else
      (standaloneInvocations.${entry.name}
        or (pkg: ''exec ${pkg}/bin/${pkg.meta.mainProgram or pkg.pname} "$ROM"'')
      )
        entry.pkg;

  # With two or more Steam virtual pads (Remote Play guests), DS and 3DS tiles
  # start split-screen (gaming/emulation/split-screen.nix) instead: one tiled
  # emulator per player, local wireless between them.
  splitScreenSystems = {
    nds = "nds";
    n3ds = "3ds";
  };
  # ds-screens prep first: the single-player screen layout for the game's role.
  # 3DS always goes through split-screen, also alone: it follows the pads,
  # so a guest joining gets their own screen without restarting anyone's game.
  # DS only with 2+ pads (melonDS can't add players to a running session yet;
  # alone it stays on RetroArch).
  splitScreenHook =
    key:
    lib.optionalString
      ((config.gaming.emulation.splitScreen.enable or false) && splitScreenSystems ? ${key})
      (
        if key == "n3ds" then
          ''exec /run/current-system/sw/bin/split-screen 3ds "$ROM"; ''
        else
          ''/run/current-system/sw/bin/ds-screens prep ${key} "$ROM" || true; if [ "$(grep -c 'Name="Microsoft X-Box 360 pad' /proc/bus/input/devices)" -ge 2 ]; then exec /run/current-system/sw/bin/split-screen ${splitScreenSystems.${key}} "$ROM"; fi; ''
      );
  caseBranch =
    key: "    ${key}) ${splitScreenHook key}${invocationFor (selectedEntryFor ecfg.platforms key)} ;;";
  dispatchCases = lib.concatStringsSep "\n" (map caseBranch enabledKeys);

  # App tiles that still go through bigpicture-retroarch (so they get the
  # owner/play-together preamble, launch.pid, controller prep and the Steam
  # game identity) end in a plain exec of their launcher.
  appDispatchCases = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (name: cmd: "    ${name}) exec ${cmd} ;;") cfg.appDispatches
  );

  gamemodeReexec = lib.optionalString config.programs.gamemode.enable ''
    if [ -z "''${BIGPICTURE_GAMEMODE:-}" ]; then
      export BIGPICTURE_GAMEMODE=1
      exec ${pkgs.gamemode}/bin/gamemoderun "$0" "$@"
    fi
  '';

  bigpictureRetroarch = pkgs.writeShellScriptBin "bigpicture-retroarch" (
    builtins.replaceStrings
      [
        "@dispatchCases@"
        "@appDispatches@"
        "@controllerPrep@"
        "@playTogetherRedirect@"
        "@gamemodeReexec@"
      ]
      [
        "${dispatchCases}"
        appDispatchCases
        controllerPrep
        cfg.playTogetherRedirect
        gamemodeReexec
      ]
      (builtins.readFile ./bigpicture-retroarch.sh)
  );

  infoBranch =
    key:
    let
      entry = selectedEntryFor ecfg.platforms key;
    in
    if entry.retroarch or false then
      "    ${key}) echo 'retroarch ${entry.core}' ;;"
    else
      "    ${key}) echo 'standalone ${entry.name}' ;;";

  bigpictureEmulatorInfo = pkgs.writeShellScriptBin "bigpicture-emulator-info" ''
    case "''${1:-}" in
    ${lib.concatStringsSep "\n" (map infoBranch enabledKeys)}
      *) exit 1 ;;
    esac
  '';

  bigpictureTrack = pkgs.writeShellScriptBin "bigpicture-track" ''
    exec ${pkgs.lua5_3}/bin/lua ${luaDir}/bigpicture-tui-track.lua "$@"
  '';
in
{
  options.gaming.bigpicture.appDispatches = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = { };
    description = "Extra bigpicture-retroarch dispatch keys: name -> command. Lets an app tile run through the ROM launcher (launch.pid, controller prep, the play-together donor) while its launcher still finds the game itself.";
  };

  options.gaming.bigpicture.playTogetherRedirect = lib.mkOption {
    type = lib.types.lines;
    default = "";
    internal = true;
    description = "Shell run at the top of bigpicture-retroarch, before anything else (set by gaming/streaming/play-together.nix).";
  };

  config = mkIf (cfg.enable && cfg.parts.library) {
    environment.systemPackages = [
      bigpictureRetroarch
      bigpictureEmulatorInfo
    ]
    ++ lib.optional cfg.parts.loadingScreen bigpictureTrack;
  };
}
