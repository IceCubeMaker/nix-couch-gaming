# modules/bigpicture/pegasus-themes.nix
#
# The theme picker for Pegasus: gaming.bigpicture.pegasus.theme names one of
# the themes below, that one alone is fetched and linked into Pegasus's
# themes folder, and Pegasus is pointed at it. Every other theme costs
# nothing -- Nix only builds the fetchFromGitHub the chosen name refers to --
# which is why this can carry a catalogue rather than a single pinned theme.
#
# Why not flake inputs: an input is locked and fetched for the whole flake
# whether or not anything reads it, so eight themes would mean eight repos
# downloaded on every machine, including the ones nobody picked. Pinned
# fetchFromGitHub keeps the "choose one" shape honest. Refresh a pin with
# `nix flake prefetch --json github:<owner>/<repo>`, which prints both the
# rev and the SRI hash these want.
#
# Themes are linked, not copied, and the link target is a store path held
# alive by this generation's closure. That is also how it can go wrong: a
# generation that does *not* select a theme stops referencing it, and the
# next garbage collection takes it -- which is exactly how the hand-installed
# themes here ended up as seven dangling symlinks under
# ~/.config/pegasus-frontend/themes. Anything hand-installed into that folder
# (FlatFlix-master, MinimisPolished) is untouched by this module; it only
# owns the names it creates.
#
# Options: gaming.bigpicture.pegasus.theme — gaming / "Big Picture".
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkIf mkOption types;
  cfg = config.gaming.bigpicture;
  pcfg = cfg.pegasus;
  user = config.gaming.user;

  # Ordered by how widely used each one is (GitHub stars, checked 2026-09-21),
  # because that ordering is what the Setup Manager shows and "the popular one
  # first" is the useful default for someone who has not tried any of them.
  # `name` is the theme's own name from its theme.cfg -- Pegasus shows that
  # string in its menu, and it does not always match the repo name.
  themes = {
    gameOS = {
      owner = "PlayingKarrde";
      repo = "gameOS";
      rev = "7a5a5223ff7371d0747a7c5d3a3b8f2f5e36b4f2";
      hash = "sha256-EBpIe0aw1FO7DzB6F3oAWD5FRLF2iZGtOHllMxuamdc=";
      name = "gameOS";
      blurb = "Console-style rows of box art with a big hero banner. The most widely used Pegasus theme by a wide margin.";
    };
    npe = {
      owner = "riquenunes";
      repo = "pegasus-theme-npe";
      rev = "4c6c0d87e766f8f231e93507a94254447d3bebbe";
      hash = "sha256-i8xvs0TbPtH9VrMbUidzBF2+3G1RMf4lQP4pAPhc91Y=";
      name = "New Pegasus Experience";
      blurb = "Xbox 360 NXE dashboard look: horizontal blades of tiles.";
    };
    shinretro = {
      owner = "TigraTT-Driver";
      repo = "shinretro";
      rev = "6718e747e6ac39ed5613b0af2de3083769ae0dbc";
      hash = "sha256-lV4xHff0ARRRyB66xNY/adoHhPsQVJ6u49bftt1PuuA=";
      name = "shinretro";
      blurb = "Heavily tweakable, ships its own system artwork for a lot of platforms. The largest of these (~130MB).";
    };
    neoretro = {
      owner = "valsou";
      repo = "neoretro";
      rev = "65434d9d691c8795c52b02f7d6adf71793add2ca";
      hash = "sha256-HYL5bHvcoNrU7kFjGR7c7tc2WYKlwStiw+iBa2zHgc8=";
      name = "neoretro";
      blurb = "Clean retro layout built around per-system artwork and console logos.";
    };
    flixnet = {
      owner = "mmatyas";
      repo = "pegasus-theme-flixnet";
      rev = "5dad67333612cfa347a065000f26725edfde6069";
      hash = "sha256-N/RQff7TIEPo3ezRvD0SZo9NW92cMnsV6BKrm+2tzeY=";
      name = "Flixnet";
      blurb = "Streaming-service rows, by Pegasus's own author. Tiny and dependable.";
    };
    library = {
      owner = "Fr75s";
      repo = "library";
      rev = "dd44cb3c00ca14b1bc8eaadb96f385a09b372984";
      hash = "sha256-RMoZqMuikpQ8YRPu4zU2coDrPyma+JidDgOotbtUn+A=";
      name = "Library";
      blurb = "Steam Deck style library: a grid with a details pane.";
    };
    homage = {
      owner = "asdfgasfhsn";
      repo = "pegasus-theme-homage";
      rev = "afcf0be9ec0d2298fc69381bcb72e3dd7b46e0db";
      hash = "sha256-l177f8uXup/MOXXexqj1Jf3DHM0ekunkAQEXaz+19Gs=";
      name = "Homage";
      blurb = "Minimal text-forward list that leans on wheel art rather than boxes.";
    };
    grid = {
      owner = "mmatyas";
      repo = "pegasus-theme-grid";
      rev = "5951db6f2a4fe0db6a4fd6f00da1f280cadfa536";
      hash = "sha256-4a+GLP2Mf5JtoVyPcAVHFaQJTwwUkSlNtKm2e6nB1tk=";
      name = "Pegasus Grid";
      blurb = "A plain grid of covers. The fallback when a fancier theme fights the TV.";
    };
  };

  themeNames = lib.attrNames themes;

  themeSrc =
    key:
    let
      t = themes.${key};
    in
    pkgs.fetchFromGitHub {
      name = "pegasus-theme-${key}";
      inherit (t)
        owner
        repo
        rev
        hash
        ;
    };

  selected = pcfg.theme;
  # "none" leaves the themes folder and settings.txt alone, for a
  # hand-installed theme this catalogue does not carry.
  managing = cfg.enable && cfg.frontend == "pegasus" && selected != "none";

  configDir = "/home/${user}/.config/pegasus-frontend";
  # Pegasus stores the theme as a path relative to its config dir, trailing
  # slash included -- "themes/gameOS/". Not the theme's display name.
  themeValue = "themes/${selected}/";

  lua = pkgs.lua5_3;
in
{
  options.gaming.bigpicture.pegasus.theme = mkOption {
    type = types.enum ([ "none" ] ++ themeNames);
    default = "gameOS";
    description = ''
      Which Pegasus theme to install and use. Only the selected one is
      downloaded. Switching theme inside Pegasus still works; it holds until
      the next rebuild, which restores the one chosen here.

    ''
    + lib.concatStringsSep "\n" (lib.mapAttrsToList (key: t: "${key} (${t.name}) — ${t.blurb}") themes)
    + ''

      none — install no theme and leave Pegasus's own setting alone; use this
      if you have hand-installed a theme into ~/.config/pegasus-frontend/themes.
    '';
  };

  config = mkIf managing {
    # L+ replaces whatever is at that name, so switching themes cleans up the
    # previous link instead of leaving it behind.
    systemd.tmpfiles.rules = [
      "d ${configDir}/themes 0755 ${user} users -"
      "L+ ${configDir}/themes/${selected} - - - - ${themeSrc selected}"
    ];

    home-manager.users."${user}".home.activation.pegasusTheme = ''
      ${lua}/bin/lua ${../../lua/bigpicture/scrape/pegasus-theme.lua} ${lib.escapeShellArg themeValue} \
        ${lib.escapeShellArg "${configDir}/settings.txt"}
    '';
  };
}
