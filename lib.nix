# gaming/lib.nix
# The small helper API that is not itself a NixOS module. Works the same with
# or without flakes:
#
#   with flakes:    (inputs.gaming.lib.settingsFile ./game-settings.json)
#   without flakes: ((import (gaming + "/lib.nix")).settingsFile ./game-settings.json)
{
  # Where the Emulator Settings app saves the values it edits at runtime.
  # Give it the path of your own JSON file; a missing file means no overrides.
  settingsFile = import ./modules/games/game-settings-overrides.nix;
}
