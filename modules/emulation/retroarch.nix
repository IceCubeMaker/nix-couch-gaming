# modules/emulation/retroarch.nix
# The RetroArch front-end's own options: which libretro cores to install and
# the settings it starts with. Kept beside emulation.nix (which imports it) so
# neither file grows past the size cap -- emulation.nix owns the platform
# choices and builds the single RetroArch package from these options plus the
# cores those choices need.
# Options: gaming.emulation.retroarch.*  — gaming.
{ lib, pkgs, ... }:

let
  inherit (lib) mkOption mkEnableOption types;

  # One RetroArch setting. `kind` is the TUI editor kind; `choices` is only
  # meaningful for enums. Order is local to the Settings submenu.
  mkSetting =
    {
      kind,
      type,
      default,
      label,
      description,
      order,
      choices ? null,
    }:
    mkOption { inherit type default description; }
    // {
      inherit label;
      meta = {
        inherit kind;
        category = "gaming";
        subcategory = "Emulation/RetroArch/Settings";
        inherit order;
      }
      // lib.optionalAttrs (choices != null) { inherit choices; };
    };
in
{
  options.gaming.emulation.retroarch = {
    # RetroArch is installed automatically when a platform above uses one of
    # its cores. This toggle is for the case where nothing above does, but the
    # cores or settings below are still wanted.
    enable = mkEnableOption "the RetroArch front-end" // {
      default = false;
      label = "RetroArch";
      description = "Install RetroArch even when no platform above uses a RetroArch core. Turn this on if you only want the extra cores or the settings below.";
      meta = {
        kind = "bool";
        category = "gaming";
        subcategory = "Emulation/RetroArch";
        order = 0;
      };
    };

    # Every libretro core nixpkgs ships, as an on/off row. The platform choices
    # above already pull in the cores they need, so this is for a system those
    # choices do not cover -- turning one on adds it to the same RetroArch.
    # Filtered to derivations: pkgs.libretro is a scope, so its attribute names
    # also include nixpkgs plumbing (callPackage, override, packages,
    # mkLibretroCore, ...) which are functions, not cores -- offering those as
    # toggles would create options that break the build if enabled.
    cores = lib.mapAttrs (
      name: _:
      mkEnableOption "the ${name} RetroArch core"
      // {
        default = false;
        label = name;
        description = "Install RetroArch's ${name} core. Turn this on for a system the platform choices above do not cover.";
        meta = {
          kind = "bool";
          category = "gaming";
          subcategory = "Emulation/RetroArch/Cores";
          order = 0;
        };
      }
    ) (lib.filterAttrs (_: pkg: lib.isDerivation pkg) pkgs.libretro);

    coreOptions = mkOption {
      type = types.attrsOf (types.attrsOf types.str);
      default = { };
      example = {
        melonDS.melonds_threaded_renderer = "enabled";
      };
      description = "Core options per core (the core's name as RetroArch shows it), written into that core's override file on every rebuild.";
    };

    coreSettings = mkOption {
      type = types.attrsOf (types.attrsOf types.str);
      default = { };
      example = {
        melonDS.video_driver = "glcore";
      };
      description = "RetroArch settings for one core only (its config/<core>/<core>.cfg override), e.g. a different video driver for a core whose best renderer needs OpenGL. Written on every rebuild.";
    };

    settings = {
      videoDriver = mkSetting {
        kind = "enum";
        type = types.enum [
          "gl"
          "glcore"
          "vulkan"
          "sdl2"
        ];
        default = "gl";
        choices = [
          "gl"
          "glcore"
          "vulkan"
          "sdl2"
        ];
        label = "Video driver";
        description = "How RetroArch draws the picture. Vulkan is fastest on most modern GPUs; GL is the safe default.";
        order = 1;
      };

      videoFullscreen = mkSetting {
        kind = "bool";
        type = types.bool;
        default = true;
        label = "Full screen";
        description = "Start games in full screen instead of in a window.";
        order = 2;
      };

      videoVsync = mkSetting {
        kind = "bool";
        type = types.bool;
        default = true;
        label = "VSync";
        description = "Sync drawing to the monitor to avoid screen tearing. Can add a little input lag.";
        order = 3;
      };

      videoSmooth = mkSetting {
        kind = "bool";
        type = types.bool;
        default = false;
        label = "Smooth scaling";
        description = "Blur the picture when scaling it to the screen. Off keeps sharp pixels.";
        order = 4;
      };

      videoThreaded = mkSetting {
        kind = "bool";
        type = types.bool;
        default = false;
        label = "Threaded video";
        description = "Draw the picture on a second thread for smoother frame pacing, at the cost of a little input lag.";
        order = 5;
      };

      audioDriver = mkSetting {
        kind = "enum";
        type = types.enum [
          "pulse"
          "pipewire"
          "alsa"
          "sdl2"
        ];
        default = "pulse";
        choices = [
          "pulse"
          "pipewire"
          "alsa"
          "sdl2"
        ];
        label = "Audio driver";
        description = "How RetroArch sends sound to the system. PulseAudio is the safe default; PipeWire works on newer systems.";
        order = 6;
      };

      audioVolume = mkSetting {
        kind = "float";
        type = types.float;
        default = 0.0;
        label = "Volume (dB)";
        description = "RetroArch's own volume in decibels, from -80 (silent) to 12. 0 leaves the system volume alone.";
        order = 7;
      };

      audioMute = mkSetting {
        kind = "bool";
        type = types.bool;
        default = false;
        label = "Mute";
        description = "Start RetroArch with its sound muted.";
        order = 8;
      };

      menuDriver = mkSetting {
        kind = "enum";
        type = types.enum [
          "ozone"
          "xmb"
          "glui"
          "rgui"
        ];
        default = "ozone";
        choices = [
          "ozone"
          "xmb"
          "glui"
          "rgui"
        ];
        label = "Menu style";
        description = "The look of RetroArch's own menu.";
        order = 9;
      };

      menuScaleFactor = mkSetting {
        kind = "float";
        type = types.float;
        default = 1.0;
        label = "Menu size";
        description = "Scale RetroArch's menu up or down. 1.0 is normal.";
        order = 10;
      };

      menuShowCoreUpdater = mkSetting {
        kind = "bool";
        type = types.bool;
        default = true;
        label = "Show core updater";
        description = "Offer to download and update cores from inside RetroArch's menu.";
        order = 11;
      };

      inputMaxUsers = mkSetting {
        kind = "int";
        type = types.int;
        default = 8;
        label = "Controllers";
        description = "How many controllers RetroArch should accept at once.";
        order = 12;
      };

      joypadDriver = mkSetting {
        kind = "enum";
        type = types.enum [
          "udev"
          "sdl2"
        ];
        default = "udev";
        choices = [
          "udev"
          "sdl2"
        ];
        label = "Controller driver";
        description = "How RetroArch reads controllers. sdl2 honours Steam Input (it sees only Steam's virtual pads, so one controller is never two players); udev reads every pad directly.";
        order = 12;
      };

      netplayNickname = mkSetting {
        kind = "str";
        type = types.str;
        default = "";
        label = "Netplay nickname";
        description = "The name other players see when you play over the network. Leave empty to be asked inside RetroArch.";
        order = 13;
      };

      rewindEnable = mkSetting {
        kind = "bool";
        type = types.bool;
        default = false;
        label = "Rewind";
        description = "Allow rewinding gameplay at any moment. Uses extra memory.";
        order = 14;
      };

      autosaveInterval = mkSetting {
        kind = "int";
        type = types.int;
        default = 10;
        label = "Autosave interval";
        description = "How often (in seconds) RetroArch saves in the background while you play.";
        order = 15;
      };

      savestateAutoIndex = mkSetting {
        kind = "bool";
        type = types.bool;
        default = false;
        label = "Save-state slots";
        description = "Number each save state automatically instead of overwriting the current slot.";
        order = 16;
      };

      configSaveOnExit = mkSetting {
        kind = "bool";
        type = types.bool;
        default = true;
        label = "Save config on exit";
        description = "Write RetroArch's own settings back to disk when it closes.";
        order = 17;
      };

      threadedDataRunloop = mkSetting {
        kind = "bool";
        type = types.bool;
        default = true;
        label = "Threaded runloop";
        description = "Run the emulator core on its own thread. Helps performance on multi-core systems.";
        order = 18;
      };

      logVerbosity = mkSetting {
        kind = "bool";
        type = types.bool;
        default = false;
        label = "Verbose logging";
        description = "Write detailed logs, useful when troubleshooting a game that will not start.";
        order = 19;
      };

      shader = mkSetting {
        kind = "enum";
        type = types.enum [
          "none"
          "sharp-bilinear"
          "crt"
        ];
        choices = [
          "none"
          "sharp-bilinear"
          "crt"
        ];
        default = "none";
        label = "Shader";
        description = "A filter for every game. sharp-bilinear keeps pixel art crisp at any screen size without uneven pixels; crt imitates an old TV with scanlines. A shader saved from RetroArch's own menu for one core or game still wins.";
        order = 20;
      };

      preemptiveFrames = mkSetting {
        kind = "bool";
        type = types.bool;
        default = false;
        label = "Lower input lag (preemptive frames)";
        description = "Hide one frame of the game's built-in input delay by re-running a frame whenever a button changes. Costs a little CPU; turn off if a core stutters.";
        order = 21;
      };

      maxSwapchainImages = mkSetting {
        kind = "int";
        type = types.ints.between 1 4;
        default = 3;
        label = "Max swapchain images";
        description = "How many frames the Vulkan driver may queue. 2 shows each frame one refresh sooner than 3; 1 only without vsync.";
        order = 22;
      };

      frameDelayAuto = mkSetting {
        kind = "bool";
        type = types.bool;
        default = false;
        label = "Automatic frame delay";
        description = "Run each frame as late as the spare time allows, so the input it reads is fresher. Backs off on its own when a core needs the time.";
        order = 23;
      };
    };
  };
}
