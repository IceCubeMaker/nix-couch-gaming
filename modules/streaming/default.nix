# gaming/modules/streaming/default.nix
# Streaming: Steam Remote Play, and Remote Play Together for the emulators.
{ ... }:

{
  imports = [
    ./steam-remote-play.nix
    ./play-together.nix
    ./steam-remote-audio.nix
  ];
}
