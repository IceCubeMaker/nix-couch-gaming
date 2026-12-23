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
  # An enum's own values come back sorted as text ("16x" before "1x",
  # "No Filter" in the middle), so those are put in menu order instead.
  valuesOfOption = option: option.meta.choices or (menuOrder (valuesOf option.type));

  # Menu order for text values: the "leave it alone" choice first (Default,
  # Off, None, ...), then by leading number (1x, 2x, ..., 16x), then by name.
  firstChoices = [
    "default"
    "off"
    "none"
    "no filter"
    "native"
    "auto"
  ];
  menuOrder =
    values:
    let
      key =
        v:
        let
          n = builtins.match "([0-9]+).*" v;
        in
        {
          rank =
            if lib.elem (lib.toLower v) firstChoices then
              0
            else if n != null then
              1
            else
              2;
          num = if n != null then lib.toIntBase10 (builtins.head n) else 0;
        };
      before =
        a: b:
        let
          x = key a;
          y = key b;
        in
        if x.rank != y.rank then
          x.rank < y.rank
        else if x.num != y.num then
          x.num < y.num
        else
          a < b;
    in
    if lib.all builtins.isString values then lib.sort before values else values;

  # How a value reads in a menu when the setting gives no labels of its own:
  # On/Off, whole floats without decimals, all-lowercase text ("auto", "off")
  # with a capital first letter; other text ("xBRZ") as it is.
  defaultLabel =
    v:
    if builtins.isBool v then
      (if v then "On" else "Off")
    else if builtins.isFloat v && v == builtins.floor v then
      toString (builtins.floor v)
    else if builtins.isString v && v != "" && lib.toLower v == v then
      lib.toUpper (builtins.substring 0 1 v) + builtins.substring 1 (builtins.stringLength v) v
    else
      toString v;

  # Labels for render-scale values: 1 -> "1x (native)", 4 -> "4x".
  scaleLabel = v: if v == 1 then "1x (native)" else "${toString v}x";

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
      ...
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
      labels ? null,
    }:
    let
      all = lib.unique (values ++ [ current ]);
    in
    {
      inherit id;
      label = option.label or (lib.last option.loc);
      description = option.description or "";
      default = current;
      values = all;
      # what the menu shows for each of `values`, in the same order
      labels = map (if labels != null then labels else defaultLabel) all;
    };

  # The per-emulator half of a menu table: id, current value and the values
  # the menu offers for one setting. `menuValues` overrides that last part
  # (friendly labels, or a subset of an enum); `menuLabels` gives a function
  # value -> shown text for a setting (default: defaultLabel).
  of =
    {
      prefix,
      current,
      options,
      menuValues ? { },
      menuLabels ? { },
    }:
    name:
    {
      id = "${prefix}.${name}";
      current = current.${name};
      values = menuValues.${name} or (valuesOfOption options.${name});
      labels = menuLabels.${name} or null;
    };
}

