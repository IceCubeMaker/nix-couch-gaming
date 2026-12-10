# modules/controllers/wiimote-mouse.nix
# Point at the screen with a Wii Remote and a sensor bar, the same way a
# real Wii does: the remote's built-in IR camera watches the two bright
# spots on the sensor bar, and the system pointer follows wherever the
# remote is aimed (scripts/controllers/wiimote-mouse.py). Runs entirely on the
# kernel's own hid-wiimote driver -- already in NixOS's default kernel,
# nothing extra to build or enable for the driver itself. Pairing and
# reconnect reuse the existing gamepad Bluetooth trust machinery in
# gaming/modules/controllers/controllers.nix, which now also recognises a Wii Remote's
# "Nintendo RVL-CNT-01" advertised name.
#
# None of this has been run against real hardware -- see the script's own
# docstring for exactly what's taken from the kernel driver's source
# (high confidence) versus this module's own judgment calls (the button
# mapping, the sensor-bar-position offset).
#
# Options: gaming.wiimote.* — gaming / Controllers.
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
    ;
  cfg = config.gaming.wiimote;
  user = config.gaming.user;

  pythonEnv = pkgs.python3.withPackages (ps: [ ps.evdev ]);
  wiimoteMouse = pkgs.writeShellScriptBin "wiimote-mouse" ''
    exec ${pythonEnv}/bin/python3 ${../../scripts/controllers/wiimote-mouse.py} "$@"
  '';
in
{
  options.gaming.wiimote = {
    enable = mkEnableOption "controlling the mouse pointer with a Wii Remote and sensor bar" // {
      default = false;
      label = "Wii Remote pointer";
      meta = {
        kind = "bool";
        category = "gaming";
        subcategory = "Controllers";
        order = 20;
      };
    };

    sensorBarPosition =
      mkOption {
        type = types.enum [
          "top"
          "bottom"
        ];
        default = "top";
        description = "Where the sensor bar sits relative to the screen -- the same coarse calibration choice the Wii's own system settings offer, used to correct the pointer's vertical reading. If the cursor reads consistently high or low even after picking the right side, the correction amount itself can be tuned via the wiimote-mouse systemd service's WIIMOTE_BAR_OFFSET environment variable.";
      }
      // {
        label = "Sensor bar position";
        meta = {
          kind = "enum";
          category = "gaming";
          subcategory = "Controllers";
          choices = [
            "top"
            "bottom"
          ];
          order = 21;
          requires = {
            op = "truthy";
            path = "gaming.wiimote.enable";
          };
        };
      };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [ wiimoteMouse ];

    # Same uinput access gamepad-nav needs -- kept independent of
    # gaming.controllers.enable since this feature stands on its own.
    hardware.uinput.enable = true;
    users.users.${user}.extraGroups = [
      "input"
      "uinput"
    ];

    systemd.user.services.wiimote-mouse = {
      description = "Wii Remote pointer (IR camera -> mouse cursor)";
      wantedBy = [ "default.target" ];
      environment = {
        WIIMOTE_SENSOR_BAR = cfg.sensorBarPosition;
      };
      serviceConfig = {
        ExecStart = "${wiimoteMouse}/bin/wiimote-mouse";
        Restart = "always";
        RestartSec = 3;
        Nice = 5;
      };
    };
  };
}
