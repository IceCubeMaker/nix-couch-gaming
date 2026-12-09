# Shared mkOption-with-meta helper for the per-emulator settings modules.
# Callers pass their subcategory and requires so each emulator keeps its own.

{
  lib,
  mkOption,
  subcategory,
  requires,
}:
{
  kind,
  type,
  default,
  label,
  description,
  order,
  choices ? null,
}:
mkOption { inherit type default description; }
// {
  inherit label;
  meta = {
    inherit
      kind
      subcategory
      requires
      order
      ;
    category = "gaming";
  }
  // lib.optionalAttrs (choices != null) { inherit choices; };
}
