# gaming/modules/emulation/menu-setting.nix
# Helpers for emulator settings the player may change from a menu.
#
# A menu setting's value in Nix is only its default. The spec file then holds
# one set of lines per value the menu offers, each tagged with the setting's
# id, that value and whether it is the default; lua/emulation/emulation-settings.lua
# writes the player's pick (from ~/.local/state/couch-gaming) or the default.
# Settings without these tags are fixed: written from Nix on every apply.
{ lib }:

rec {
  # The values a menu can offer for an option type: both bools, every enum
  # value. Other types need their values listed (`values = [ ... ]`).
  valuesOf =
    type:
    if type.name == "bool" then
      [
        true
        false
      ]
    else if type.name == "enum" then
      type.functor.payload.values
    else
      throw "menu-setting: list the menu values for an option of type ${type.name}";

  # The same for an option, in the order its own choice list gives (if any).
  valuesOfOption = option: option.meta.choices or (valuesOf option.type);

  # Spec lines for one menu setting.
  #   id       "<emulator>.<option>", e.g. "dolphin.msaa"
  #   current  the value set in Nix (the default)
  #   values   what the menu offers (the default is added if missing)
  #   lines    value -> [ spec line ] (the same lines a fixed setting would use)
  lines =
    {
      id,
      current,
      values,
      lines,
    }:
    lib.concatMap (
      v: map (l: "${l}\t${id}\t${builtins.toJSON v}\t${if v == current then "1" else "0"}") (lines v)
    ) (lib.unique (values ++ [ current ]));

  # The menu's description of one setting (written to /etc/couch-gaming/settings.json).
  entry =
    {
      id,
      option,
      current,
      values,
    }:
    {
      inherit id;
      label = option.label or (lib.last option.loc);
      description = option.description or "";
      default = current;
      values = lib.unique (values ++ [ current ]);
    };

  # The per-emulator half of a menu table: id, current value and the values
  # the menu offers for one setting. `menuValues` overrides that last part
  # (friendly labels, or a subset of an enum).
  of =
    { prefix, current, options, menuValues ? { } }:
    name:
    {
      id = "${prefix}.${name}";
      current = current.${name};
      values = menuValues.${name} or (valuesOfOption options.${name});
    };
}

