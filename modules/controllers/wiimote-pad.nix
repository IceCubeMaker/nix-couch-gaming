# modules/controllers/wiimote-pad.nix
# Wii Remotes as Xbox pads for Steam (scripts/controllers/wiimote-pad.py): Steam Input
# doesn't support Wii Remotes, so each paired remote (with Nunchuk or Classic
# Controller) gets a virtual Xbox 360 pad that drives Big Picture and games
# like any pad, one player per remote. While Dolphin runs the pads go away and
# Dolphin uses the remotes itself (pointer, motion, speaker); the controller
# prep gives the Wii slots after them to Steam's pads (Remote Play guests).
# Pairing and reconnect: the gamepad Bluetooth trust in
# modules/controllers/controllers.nix ("Nintendo RVL-CNT-01").
#
# Options: gaming.wiimote.pad.* — gaming / Controllers.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf mkEnableOption;
  cfg = config.gaming.wiimote;
  user = config.gaming.user;

  pythonEnv = pkgs.python3.withPackages (ps: [ ps.evdev ]);
  wiimotePad = pkgs.writeShellScriptBin "wiimote-pad" ''
    exec ${pythonEnv}/bin/python3 ${../../scripts/controllers/wiimote-pad.py} "$@"
  '';
in
{
  options.gaming.wiimote.pad.enable =
    mkEnableOption "Wii Remotes as Xbox pads for Steam and multiplayer"
    // {
      default = false;
      description = "Each paired Wii Remote (with Nunchuk or Classic Controller) works as a pad in Steam Big Picture and games, one player per remote. Dolphin uses the remotes directly while it runs, with pointer and motion.";
    };

  config = mkIf cfg.pad.enable {
    assertions = [
      {
        assertion = !cfg.enable;
        message = "gaming.wiimote.pad and gaming.wiimote (the pointer) both claim the Wii Remotes; enable one.";
      }
    ];

    environment.systemPackages = [ wiimotePad ];
    hardware.uinput.enable = true;
    users.users.${user}.extraGroups = [
      "input"
      "uinput"
    ];

    # The remote's own input nodes are no joystick or keyboard to anyone
    # else. Steam made each remote a second, dead player next to its bridge
    # pad (tested with a fake remote), and the desktop read its D-pad as
    # arrow keys; wiimote-pad finds them by name.
    services.udev.extraRules = ''
      SUBSYSTEM=="input", ATTRS{name}=="Nintendo Wii Remote*", ENV{ID_INPUT_JOYSTICK}="", ENV{ID_INPUT_KEY}="", ENV{ID_INPUT_KEYBOARD}=""
    '';

    # Dolphin talks to a paired remote through its hidraw node, and the
    # game-devices rules only match USB-style vendor attributes, which a
    # Bluetooth remote's hidraw parent doesn't have. The uaccess tag has to be
    # set before 73-seat-late applies the ACL (in 99-local a remote that
    # connects mid-session got no ACL), hence its own 72-zz file, like the
    # Bigben rule in modules/controllers/udev.nix.
    services.udev.packages = [
      (pkgs.writeTextDir "lib/udev/rules.d/72-zz-wiimote-hidraw.rules" ''
        ACTION!="remove", SUBSYSTEM=="hidraw", KERNELS=="0005:057E:0306.*", TAG+="uaccess"
        ACTION!="remove", SUBSYSTEM=="hidraw", KERNELS=="0005:057E:0330.*", TAG+="uaccess"
      '')
    ];

    systemd.user.services.wiimote-pad = {
      description = "Wii Remotes as Xbox pads (Steam Input can't read them)";
      wantedBy = [ "default.target" ];
      serviceConfig = {
        ExecStart = "${wiimotePad}/bin/wiimote-pad";
        Restart = "always";
        RestartSec = 3;
        Nice = 5;
      };
    };
  };
}
