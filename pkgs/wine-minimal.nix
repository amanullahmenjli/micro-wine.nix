# The parts of Wine that a command-line program needs, copied so that the full Wine isn't kept.
# With a file goes all that it needs, so that nothing is missing in here. `parts` adds to them:
#   modules     Windows files (DLLs, programs, drivers), also in 32 bits with `enable32Bit`
#   modules64   the same, only ever in 64 bits
#   nls         language tables (without .nls)
#   fonts       whether to have Wine's fonts
{ lib, runCommandLocal, writeText, python3Minimal, callPackage, wine, enable32Bit ? false, parts ? { } }:

let
  base = import ./wine-base.nix;
  needs = callPackage ./wine-needs.nix { inherit wine; };
  all = lib.genAttrs [ "modules" "modules64" "nls" ] (name: lib.unique (base.${name} ++ parts.${name} or [ ]));
in
runCommandLocal "wine-minimal-${wine.version}"
{
  nativeBuildInputs = [ python3Minimal ];
  passthru = { root = ""; inherit (wine) version; full = wine; };
  meta = wine.meta // { description = "The parts of Wine that small programs need"; };
} ''
  python3 -I ${../runtime/wine_minimal.py} \
    ${writeText "wine-parts.json" (builtins.toJSON (all // { inherit enable32Bit; fonts = parts.fonts or false; inherit (base) wow64; without = lib.attrNames base.without; }))} \
    ${needs} "${wine}/${wine.root}" $out
''
