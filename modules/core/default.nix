# modules/core/default.nix
# Shared facts and global tweaks every other gaming module builds on.
{ ... }:

{
  imports = [
    ./interface.nix
    ./gaming.nix
    ./prime-offload-games.nix
  ];
}
