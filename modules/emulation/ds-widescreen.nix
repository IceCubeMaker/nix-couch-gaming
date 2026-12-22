# gaming/modules/emulation/ds-widescreen.nix
#
# Widescreen one-screen variants of DS games, as tiles of their own next to
# the normal ones. TWiLight Menu++'s widescreen hacks (Action Replay codes)
# make a game draw its 3D for a wider top screen; the variant shows that top
# screen alone at 16:9, so it fits only games played on the top screen
# (the bottom one a map or status display).
#
# Each variant is "<ROMs>/NDS/<name>.nds", a hard link to the game's own ROM
# (the tile scan skips symlinks; same folder, so no extra space), so Steam
# gets a tile for it. RetroArch keys everything by that name:
#   cheats/melonDS/<name>.cht   the hack, 16:10 turned into 16:9, applied at load
#   config/melonDS/<name>.cfg   a 16:9 picture
#   saves/melonDS/<name>.sav    a link to the game's own save (one progress)
# and assets/ds-games.tsv gives the name the "single" role (top screen only).
# RetroArch applies the .cht at load (apply_cheats_after_load, emulation.nix).
#
# Options: gaming.emulation.dsWidescreen.games  — gaming.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption types;
  cfg = config.gaming.emulation.dsWidescreen;
  user = config.gaming.user;
  home = "/home/${user}";
  romDir = "${config.gaming.gamesPath}/ROMs/NDS";
  ra = "${home}/.config/retroarch";

  # The hacks, pinned to one TWiLight Menu++ commit.
  twilight = "86d0869358f202eb49b9f08443d6bb4357aafa70";
  hackFile =
    g:
    pkgs.fetchurl {
      url = "https://raw.githubusercontent.com/DS-Homebrew/TWiLightMenu/${twilight}/resources/widescreen/${g.hack}.bin";
      inherit (g) sha256;
    };

  # The .bin is the code as little-endian word pairs; 199A (16:10, the 3DS's
  # top screen) becomes 1C72 (16:9, a TV), as the hack authors describe.
  cheatFile =
    name: g:
    pkgs.runCommandLocal "ds-widescreen.cht" { } ''
      ${pkgs.python3}/bin/python3 - ${hackFile g} > $out <<'EOF'
      import struct, sys
      d = open(sys.argv[1], "rb").read()
      w = struct.unpack("<%dI" % (len(d) // 4), d)
      lines = ["%08X %08X" % (w[i], w[i + 1]) for i in range(0, len(w), 2)]
      code = "+".join(lines).replace("0000199A", "00001C72")
      print("cheats = 1\n")
      print('cheat0_desc = "Widescreen 16:9"')
      print('cheat0_code = "%s"' % code)
      print("cheat0_enable = true")
      EOF
    '';
in
{
  options.gaming.emulation.dsWidescreen = {
    games = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            rom = mkOption {
              type = types.str;
              description = "The game's ROM file name in the NDS folder.";
            };
            hack = mkOption {
              type = types.str;
              description = "TWiLight Menu++'s hack: <game code>-<header CRC16>, e.g. AMCE-DEF2 (FFFF fits every version).";
            };
            sha256 = mkOption {
              type = types.str;
              description = "sha256 of the hack file.";
            };
          };
        }
      );
      default = { };
      example = {
        "Mario Kart DS - Widescreen" = {
          rom = "Mario Kart DS (USA, Australia) (En,Fr,De,Es,It).nds";
          hack = "AMCE-DEF2";
          sha256 = "dff2e33a0796340e3255d7ad7e90c8325936a78337af3ae105eb464872a90667";
        };
      };
      description = "Widescreen variants of DS games, keyed by the variant's tile name. Give each a row with role \"single\" in assets/ds-games.tsv.";
    };
  };

  config = lib.mkIf (cfg.games != { }) {
    gaming.home.activation.dsWidescreen = ''
      ${lib.concatStrings (
        lib.mapAttrsToList (name: g: ''
          rom=${lib.escapeShellArg "${romDir}/${g.rom}"}
          if [ -e "$rom" ]; then
            ln -f "$rom" ${lib.escapeShellArg "${romDir}/${name}.nds"}
            mkdir -p ${ra}/cheats/melonDS ${ra}/config/melonDS ${ra}/saves/melonDS
            install -m644 ${cheatFile name g} ${lib.escapeShellArg "${ra}/cheats/melonDS/${name}.cht"}
            printf 'aspect_ratio_index = "1"\n' > ${lib.escapeShellArg "${ra}/config/melonDS/${name}.cfg"}
            ln -sfn ${lib.escapeShellArg "${lib.removeSuffix ".nds" g.rom}.sav"} \
              ${lib.escapeShellArg "${ra}/saves/melonDS/${name}.sav"}
          fi
        '') cfg.games
      )}
    '';
  };
}
