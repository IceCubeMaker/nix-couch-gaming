# modules/bigpicture/bigpicture-retroarch.sh
# The one entry point every ROM tile runs: records launch.pid, prepares the
# controllers, forces the emulator onto X11 so Steam's overlay can draw, then
# dispatches on the platform key. Inlined by modules/bigpicture/emulator-launch.nix.
set -u
SYSTEM="$1"; ROM="${2:-}"; MODE="${3:-}"; ARG="${4:-}"

# Remote Play Together hand-off (gaming/streaming/play-together.nix): a ROM
# tile started from Steam exits here and relaunches through the donor game.
# Empty unless gaming.playTogether.donorAppId is set.
@playTogetherRedirect@

# Run the emulator under Feral GameMode (CPU governor to performance while
# it runs; emulators are CPU-bound). gamemoderun execs in place, so the pid
# recorded below is still the emulator's. Empty without GameMode.
@gamemodeReexec@

# Recorded before every exec below (which replaces this shell, preserving its
# pid). The launcher and controller helpers read it to tell a ROM launched from
# Steam apart from one started from the desktop.
mkdir -p "$HOME/.cache/bigpicture"
echo $$ > "$HOME/.cache/bigpicture/launch.pid"

# optional 3rd arg "resume" (tile menu's "Resume Save State") -- RetroArch
# only; standalone emulators have no equivalent CLI and silently ignore it
RESUME_CFG=""
if [ "$MODE" = "resume" ]; then
  echo 'savestate_auto_load = "true"' > "$HOME/.cache/bigpicture/resume.cfg"
  RESUME_CFG="--appendconfig=$HOME/.cache/bigpicture/resume.cfg"
fi

# Additive, idempotent controller prep: selects already-stored SDL profiles
# for emulators whose config still points at the keyboard. Never edits maps.
@controllerPrep@ || true

# Steam's SDL_GAMECONTROLLER_IGNORE_DEVICES only covers the gamepad API, and
# Dolphin enumerates raw joysticks. Prep writes the pads Steam replaces so SDL
# skips them at the joystick layer too; without it each pad shows up twice.
BLACKLIST="$HOME/.cache/bigpicture/sdl-joystick-blacklist"
if [ -s "$BLACKLIST" ]; then
  export SDL_JOYSTICK_BLACKLIST_DEVICES="$(cat "$BLACKLIST")"
fi

# Steam's overlay (guide button / Shift+Tab: quit, audio, ...) can only draw
# into X11 windows, so run every emulator on XWayland. RetroArch, SDL, Qt and
# GTK all go native-Wayland whenever WAYLAND_DISPLAY is set.
# With Steam Input, Steam passes each physical pad's name to SDL through this
# file, and SDL folds the name into the virtual pad's GUID. Without it every
# controller is the same "Steam Virtual Gamepad" (numbered by slot), so one
# emulator mapping fits any pad model.
unset SteamVirtualGamepadInfo

if [ -n "${DISPLAY:-}" ]; then
  unset WAYLAND_DISPLAY
  export SDL_VIDEODRIVER=x11 QT_QPA_PLATFORM=xcb GDK_BACKEND=x11
fi

case "$SYSTEM" in
@dispatchCases@
@appDispatches@
  *)
    echo "bigpicture-retroarch: '$SYSTEM' is not an enabled emulation platform (gaming.emulation.platforms.$SYSTEM.enable)" >&2
    exit 1
    ;;
esac
