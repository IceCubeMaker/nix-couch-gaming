# modules/bigpicture/pegasus.nix
#
# Pegasus as a frontend choice: gaming.bigpicture.frontend = "pegasus"
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf mkEnableOption;
  cfg = config.gaming.bigpicture;
  pegasusActive = cfg.enable && cfg.frontend == "pegasus";
  user = config.gaming.user;
in
{
  options.gaming.bigpicture.pegasus = {
    enable = mkEnableOption "Pegasus frontend" // {
      default = pegasusActive;
    };
  };

  config = mkIf pegasusActive {
    environment.systemPackages = [
      # Plain pkgs.pegasus-frontend fails to compile against nixpkgs' current
      # default gcc (16.2.0): MetaFile.cpp calls a std::function with a
      # brace-enclosed initializer list, which GCC 16 no longer accepts as an
      # implicit aggregate-to-argument conversion. gcc13Stdenv instead hits a
      # link-time ABI mismatch against the cached Qt5 libs (undefined
      # reference to __cxa_call_terminate@CXXABI_1.3.15); gcc14Stdenv
      # compiles and links cleanly against them, so it's the one to use until
      # upstream pegasus-frontend or nixpkgs' default gcc moves to fix this.
      (pkgs.pegasus-frontend.override { stdenv = pkgs.gcc14Stdenv; })
      pkgs.skyscraper
    ];
  };
}
