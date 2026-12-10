# gaming/modules/default.nix
# Gaming: stores, controllers, Steam tweaks, streaming and game launchers.
{ ... }:

{
  imports = [
    ./core
    ./games
    ./stores
    ./voice
    ./console
    ./controllers
    ./streaming
    ./bigpicture
    ./emulation
  ];
}
