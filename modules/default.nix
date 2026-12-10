# gaming/modules/default.nix
# Gaming: stores, controllers, Steam tweaks, streaming and game launchers.
{ ... }:

{
  imports = [
    ./interface.nix
    ./gaming.nix
    ./prime-offload-games.nix
    ./heroic-download-limit.nix
    ./heroic-eos-overlay.nix
    ./games-tui.nix
    ./games-gui.nix
    ./game-settings-app.nix
    ./game-launcher.nix
    ./voice-chat.nix
    ./console
    ./controllers
    ./streaming
    ./bigpicture
    ./emulation
  ];
}
