# modules/controllers/default.nix
# Game controllers: drivers, pairing and navigation, plus their udev permissions.
{ ... }:

{
  imports = [
    ./wiimote-pad.nix
    ./controllers.nix
    ./udev.nix
  ];
}
