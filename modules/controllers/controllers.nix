# modules/controllers/controllers.nix
# Controller support: the driver half, the reconnect half, and the bit that
# makes a pad drive the desktop and the TUIs. All of it off by default, each
# part its own toggle.
#
#   * driver      -- xpadneo (Xbox/8BitDo rumble + button mapping) and joycond
#                    (Joy-Con pairing, started on demand by udev, not at boot).
#   * reconnect   -- trust paired pads so BlueZ reconnects without an agent,
#                    and optionally have the host page them back (autoconnect
#                    or the more insistent chase loop).
#   * gamepad-nav -- a virtual keyboard + mouse so the D-pad drives any TUI and
#                    the right stick moves the pointer. Silent while a game runs.
#
# Options: gaming.controllers.*  — gaming / Controllers.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib)
    mkIf
    mkEnableOption
    mkOption
    types
    mkForce
    optional
    optionalString
    optionalAttrs
    ;
  cfg = config.gaming.controllers;
  user = config.gaming.user;
  lua = pkgs.lua5_4;

  script = name: ../../lua/controllers/${name};

  # The vendored Lua reconnect scripts, each as its own tiny derivation.
  trustScript = script "bt-controller-trust.lua";
  autoconnectScript = script "bt-gamepad-autoconnect.lua";
  chaseScript = script "bt-gamepad-chase.lua";
  pairScript = script "pair-controller.lua";

  pair-controller = pkgs.writeShellScriptBin "pair-controller" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.bluez
        pkgs.coreutils
      ]
    }:$PATH
    exec ${lua}/bin/lua ${pairScript} "$@"
  '';

  # The pad -> keyboard/mouse daemon. python-evdev is the only sensible way to
  # both read evdev and create a uinput device; it is already used elsewhere in
  # this repo (the 3DS input bridge).
  pythonEnv = pkgs.python3.withPackages (ps: [ ps.evdev ]);
  gamepadNav = pkgs.writeShellScriptBin "gamepad-nav" ''
    exec ${pythonEnv}/bin/python3 ${../../scripts/controllers/gamepad-nav.py} "$@"
  '';
in
{
  options.gaming.controllers = {
    enable = mkEnableOption "controller support" // {
      default = false;
    };

    xpadneo = mkEnableOption "the xpadneo driver (Xbox/8BitDo rumble and buttons)" // {
      default = true;
    };

    joycond = mkEnableOption "joycond (Nintendo Joy-Con pairing)" // {
      default = true;
    };

    autoconnect = mkOption {
      type = types.enum [
        "off"
        "autoconnect"
        "chase"
      ];
      default = "autoconnect";
      description = "How hard the host works to pull a known Bluetooth pad back. off waits for the pad to page; autoconnect pages politely with backoff; chase pages on a fixed interval (best for a TV box, noisier on the radio).";
    };

    trust = mkEnableOption "trusting paired pads (reconnect without a pairing agent)" // {
      default = true;
    };

    nav = mkEnableOption "using the pad to navigate the TUIs" // {
      default = true;
    };

    # Off by default (user, 2026-12-01: "I really don't need any mouse input
    # through my controller"): the right stick moving the pointer kept
    # surfacing in games gamepad-nav did not recognise (split-screen).
    mouse = mkEnableOption "using the pad as a mouse when no game is running" // {
      default = false;
    };

    escapeHatch = mkOption {
      type = types.ints.between 0 12;
      default = 0;
      description = "Hold Guide+B for just over a second to switch to this virtual terminal (a normal text login) -- a way out of any fullscreen kiosk (gamescope-on-a-TTY or a Hyprland/Sway kiosk) that needs no keyboard and works even if the kiosk itself is stuck. 0 turns this off. VT switching is a kernel console feature, not something this option installs -- pick a VT NixOS already runs a getty on (2 is the usual free one; 1 is normally the kiosk's own).";
    };

    chords = {
      enable =
        mkEnableOption "controller hold-chords for reaching other features (power menu, on-screen keyboard, pairing, Wi-Fi) without a keyboard"
        // {
          default = false;
        };

      holdMillis = mkOption {
        type = types.ints.positive;
        default = 1200;
        description = "How long a chord (Guide + another button) must be held, in milliseconds, before it fires -- kept slow deliberately so none of them can trigger by accident.";
      };

      guideOverlay =
        mkEnableOption "a Guide tap in a game also sending Shift+Tab (Steam's overlay key)"
        // {
          # Needed where Steam's own Guide handling never reaches the game (mango);
          # on X11 Steam opens the overlay itself and the extra key closes it again.
          default = true;
          # gamepad-nav drops every in-game event except the in-game chords'
          # buttons, so the Guide tap only reaches it along with gameChords.
          description = "A short Guide tap in a game also sends Shift+Tab, Steam's overlay key (for desktops where Steam's own Guide handling never reaches the game). Only takes effect together with `chords.enable` and `chords.gameChords`: without the in-game chords gamepad-nav ignores the pad in games.";
        };

      gameChords = mkEnableOption "in-game overlay and quit chords (Guide+Back, Guide+RB)" // {
        default = false;
      };

      # Chords that press a key another part of the desktop is bound to. Off
      # unless the host has that feature (e.g. a host config with options of its own).
      powerMenu = mkEnableOption "Guide+Start presses P, for a power menu bound to it";
      osk = mkEnableOption "Guide+West presses O, for an on-screen keyboard bound to it";
      wifi = mkEnableOption "Guide+LB presses W, for a Wi-Fi picker bound to it";
    };
  };

  config = mkIf cfg.enable {
    # ── Driver half ──────────────────────────────────────────────────────────
    hardware.xpadneo.enable = mkIf cfg.xpadneo true;

    services.joycond.enable = mkIf cfg.joycond true;
    # Joy-Con pairing is demand-driven: udev starts joycond the moment a Joy-Con
    # appears, so it must NOT also come up at every boot.
    systemd.services.joycond.wantedBy = mkIf cfg.joycond (mkForce [ ]);

    # ── Reading pads and synthesizing input ──────────────────────────────────
    # input: read /dev/input/event*; uinput: create the virtual keyboard/mouse.
    hardware.uinput.enable = true;
    users.users.${user}.extraGroups = [
      "input"
      "uinput"
    ];

    environment.systemPackages = [ gamepadNav ] ++ optional cfg.trust pair-controller;

    # ── Reconnect half ───────────────────────────────────────────────────────
    hardware.bluetooth.settings = mkIf config.hardware.bluetooth.enable {
      General = {
        # Keep the adapter page-scannable: a pad woken from standby otherwise
        # finds a closed window and goes back to sleep ("it won't connect").
        FastConnectable = true;
        # 8BitDo pads re-key when switched between host slots/modes; without
        # this BlueZ rejects the new key until the device is re-paired by hand.
        JustWorksRepairing = "always";
      };
      Policy = {
        ReconnectAttempts = 7;
        ReconnectIntervals = "1,2,4,8,16,32,64";
      };
    };

    # BlueZ's input plugin defaults to ClassicBondedOnly=true, which refuses
    # to start HID on a device with no stored link key. Plenty of Bluetooth
    # gamepads -- 8BitDo pads in their non-Xbox modes among them -- complete
    # pairing without ever leaving a bond behind (Trusted: yes, Paired/Bonded:
    # no), so without this the pad looks connected while bluetoothd silently
    # rejects it every time ("Rejected connection from !bonded device" in the
    # bluetooth.service journal). This drops the link-key requirement for that
    # last step; pairing and trust are still required to get this far.
    hardware.bluetooth.input = mkIf config.hardware.bluetooth.enable {
      General = {
        ClassicBondedOnly = false;
        # Pads that idle out mid-session get their HID link torn down rather
        # than left half-open, so the next button press reconnects cleanly
        # instead of hitting an already-in-use socket.
        IdleTimeout = 0;
      };
    };

    services.udev.extraRules =
      optionalString cfg.joycond ''
        ACTION=="add", SUBSYSTEM=="hid", ATTRS{idVendor}=="057e", ATTRS{idProduct}=="2006", TAG+="systemd", ENV{SYSTEMD_WANTS}="joycond.service"
        ACTION=="add", SUBSYSTEM=="hid", ATTRS{idVendor}=="057e", ATTRS{idProduct}=="2007", TAG+="systemd", ENV{SYSTEMD_WANTS}="joycond.service"
        ACTION=="add", SUBSYSTEM=="hid", ATTRS{idVendor}=="057e", ATTRS{idProduct}=="200e", TAG+="systemd", ENV{SYSTEMD_WANTS}="joycond.service"
      ''
      + optionalString cfg.trust ''
        ACTION=="add", SUBSYSTEM=="input", ENV{ID_INPUT_JOYSTICK}=="1", TAG+="systemd", ENV{SYSTEMD_WANTS}="bt-controller-trust.service"
        # A Wii Remote never reports joystick capability -- and wiimote-pad
        # clears ID_INPUT_JOYSTICK on its nodes deliberately -- so the line
        # above never fires for one. It is also the case the Trusted flag
        # exists for: a remote leaves no link key behind, and an untrusted
        # device makes bluetoothd ask a pairing agent on every reconnect.
        # There is no agent at the Big Picture shell, so the link is refused
        # and the remote falls back to the SYNC button each session. Trusting
        # it on connect is what lets a plain button press reconnect it.
        ACTION=="add", SUBSYSTEM=="input", ATTRS{name}=="Nintendo Wii Remote*", TAG+="systemd", ENV{SYSTEMD_WANTS}="bt-controller-trust.service"
      '';

    systemd.services.bt-controller-trust = mkIf cfg.trust {
      description = "Trust paired gamepads so they reconnect without an agent";
      after = [ "bluetooth.service" ];
      wants = [ "bluetooth.service" ];
      wantedBy = [ "bluetooth.target" ];
      path = [
        pkgs.bluez
        pkgs.coreutils
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
      };
      script = "exec ${lua}/bin/lua ${trustScript}";
    };

    systemd.services.bt-gamepad-autoconnect = mkIf (cfg.autoconnect == "autoconnect") {
      description = "Reconnect trusted Bluetooth gamepads without a button press";
      after = [ "bluetooth.service" ];
      wants = [ "bluetooth.service" ];
      wantedBy = [ "bluetooth.target" ];
      path = [
        pkgs.bluez
        pkgs.coreutils
      ];
      serviceConfig = {
        Type = "simple";
        User = "root";
        Restart = "always";
        RestartSec = 5;
        Nice = 10;
        IOSchedulingClass = "idle";
      };
      script = "exec ${lua}/bin/lua ${autoconnectScript}";
    };

    systemd.services.bt-gamepad-chase = mkIf (cfg.autoconnect == "chase") {
      description = "Keep paging paired Bluetooth gamepads until they return";
      after = [ "bluetooth.service" ];
      wants = [ "bluetooth.service" ];
      wantedBy = [ "bluetooth.target" ];
      path = [
        pkgs.bluez
        pkgs.coreutils
      ];
      serviceConfig = {
        Type = "simple";
        User = "root";
        Restart = "always";
        RestartSec = 5;
        Nice = 10;
        IOSchedulingClass = "idle";
      };
      script = "exec ${lua}/bin/lua ${chaseScript}";
    };

    # ── Desktop/TUI navigation (user service) ────────────────────────────────
    systemd.user.services.gamepad-nav =
      mkIf (cfg.nav || cfg.mouse || cfg.escapeHatch != 0 || cfg.chords.enable)
        {
          description = "Gamepad desktop and TUI navigation (virtual keyboard + mouse)";
          wantedBy = [ "default.target" ];
          # Chords hold Guide plus another face/shoulder button; each one is only
          # wired up when both this master switch AND the specific feature it
          # reaches are enabled (power menu, on-screen keyboard, pairing, Wi-Fi),
          # so there's no separate "is this chord on" toggle to keep in sync with
          # the feature it's a shortcut to. The tapped key lands wherever the
          # focused window is.
          environment = {
            GAMEPAD_NAV = if cfg.nav then "1" else "0";
            GAMEPAD_MOUSE = if cfg.mouse then "1" else "0";
            # Steam-focus check on X11 window managers (mango uses mmsg).
            GAMEPAD_XDOTOOL = "${pkgs.xdotool}/bin/xdotool";
          }
          // optionalAttrs (cfg.escapeHatch != 0) {
            GAMEPAD_ESCAPE_VT = toString cfg.escapeHatch;
          }
          // optionalAttrs cfg.chords.enable (
            {
              GAMEPAD_CHORD_HOLD_MS = toString cfg.chords.holdMillis;
            }
            // optionalAttrs cfg.chords.powerMenu {
              GAMEPAD_CHORD_POWER_BUTTONS = "MODE+START";
              GAMEPAD_CHORD_POWER_KEY = "P";
            }
            // optionalAttrs cfg.chords.osk {
              GAMEPAD_CHORD_OSK_BUTTONS = "MODE+WEST";
              GAMEPAD_CHORD_OSK_KEY = "O";
            }
            // optionalAttrs cfg.trust {
              GAMEPAD_CHORD_PAIR_BUTTONS = "MODE+NORTH";
              GAMEPAD_CHORD_PAIR_KEY = "B";
            }
            // optionalAttrs cfg.chords.wifi {
              GAMEPAD_CHORD_WIFI_BUTTONS = "MODE+TL";
              GAMEPAD_CHORD_WIFI_KEY = "W";
            }
            // optionalAttrs cfg.chords.gameChords {
              GAMEPAD_GUIDE_OVERLAY = if cfg.chords.guideOverlay then "1" else "0";
              GAMEPAD_CHORD_OVERLAY_BUTTONS = "MODE+SELECT";
              GAMEPAD_CHORD_QUIT_BUTTONS = "MODE+TR";
            }
            // optionalAttrs (cfg.chords.gameChords && config.gaming.playTogether.enable) {
              GAMEPAD_CHORD_INVITE_BUTTONS = "THUMBL+THUMBR"; # off Guide: Steam takes Guide chords
            }
          );
          serviceConfig = {
            ExecStart = "${gamepadNav}/bin/gamepad-nav";
            Restart = "always";
            RestartSec = 3;
            Nice = 5;
          };
        };
  };
}
