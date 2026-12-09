# modules/bigpicture/default.nix
# Big Picture: the console-style kiosk launcher and its frontends.
{ ... }:

{
  imports = [
    ./bigpicture.nix
    ./kiosk.nix
    ./emulator-launch.nix
    ./steam-art-fit.nix
    ./steam-shortcuts.nix
    ./esde.nix
    ./pegasus.nix
    ./pegasus-themes.nix
    ./decky.nix
  ];
}
