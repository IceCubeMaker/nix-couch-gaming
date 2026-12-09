# modules/streaming/steam-remote-play.nix
# Steam Remote Play: stream a game running on this machine to the Steam Link
# app on a phone, tablet, TV or another PC. The host side is Steam itself --
# nothing to install -- so all this module does is open the ports the Steam
# Link app needs to find and reach this machine:
#
#   UDP 27036              -- peer discovery (the broadcast Steam Link listens
#                             for when it lists "computers on your network")
#   TCP 27036, 27037       -- the control connection
#   UDP 27031-27035, 10400-10401 -- the video/audio/input streams
#
# Over Tailscale no port needs opening at all (tailscale0 is a trusted
# interface, see modules/core/network.nix) -- but discovery is a LAN broadcast and
# does not cross the tailnet, so a remote phone has to add this machine by its
# tailnet IP, or pair through Steam Link Anywhere.
#
# Options: gaming.remotePlay.*  — gaming / Remote Play.
{ config, lib, ... }:

let
  inherit (lib) mkIf mkEnableOption;
  cfg = config.gaming.remotePlay;
in
{
  options.gaming.remotePlay = {
    enable = mkEnableOption "Steam Remote Play (stream games to the Steam Link app)" // {
      default = false;
      description = "Lets you play this computer's Steam games on a phone, tablet, TV or laptop running the free Steam Link app. Opens the ports Steam Link needs to find this machine on your home network. Steam has to be running and signed in for a device to connect.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.gaming.steam;
        message = "gaming.remotePlay needs gaming.steam enabled — Remote Play is a Steam feature, so there is nothing to stream from otherwise.";
      }
    ];

    # Opens UDP 27036 + 27031-27035 + 10400-10401 and TCP 27036-27037.
    programs.steam.remotePlay.openFirewall = true;
  };
}
