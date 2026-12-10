# modules/games/default.nix
# Installable games and the controller-friendly launchers/settings app.
{ ... }:

{
  imports = [
    ./games-tui.nix
    ./games-gui.nix
    ./game-settings-app.nix
    ./game-launcher.nix
  ];
}
