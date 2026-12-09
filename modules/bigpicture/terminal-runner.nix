# Shared "which terminal binary, and how to make it run a command" mapping.
# Callers pass pkgs and the configured shell so all three bigpicture modules agree.

{ pkgs, shell }:
let
  terminalPkgs = {
    kitty = pkgs.kitty;
    alacritty = pkgs.alacritty;
    foot = pkgs.foot;
    wezterm = pkgs.wezterm;
    ghostty = pkgs.ghostty;
  };
  terminalPkg = terminalPkgs.${shell.terminal};
in
{
  inherit terminalPkg;
  runInTerminal =
    cmd:
    {
      kitty = "${terminalPkg}/bin/kitty ${cmd}";
      alacritty = "${terminalPkg}/bin/alacritty -e ${cmd}";
      foot = "${terminalPkg}/bin/foot ${cmd}";
      wezterm = "${terminalPkg}/bin/wezterm start -- ${cmd}";
      ghostty = "${terminalPkg}/bin/ghostty -e ${cmd}";
    }
    .${shell.terminal};
}
