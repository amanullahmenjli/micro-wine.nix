# The parts of Wine that a command-line program needs, copied so that the full Wine isn't kept.
# `parts` adds to them:
#   modules     Windows files (DLLs, programs, drivers), also in 32 bits with `enable32Bit`
#   modules64   the same, only ever in 64 bits
#   unixLibs    Wine's libraries on the Unix side (without .so)
#   dylibs      macOS libraries that those load
#   nls         language tables (without .nls)
{ lib, runCommandLocal, wine, enable32Bit ? false, parts ? { } }:

let
  base = import ./wine-base.nix;
  arches = [ "x86_64-windows" ] ++ lib.optional enable32Bit "i386-windows";
  all = name: lib.escapeShellArgs (lib.unique (base.${name} ++ parts.${name} or [ ]));
in
runCommandLocal "wine-minimal-${wine.version}"
{
  passthru = { root = ""; inherit (wine) version; full = wine; };
  meta = wine.meta // { description = "The parts of Wine that small programs need"; };
} ''
  root=${lib.escapeShellArg "${wine}/${wine.root}"}
  mkdir -p $out/bin $out/lib/wine/x86_64-unix $out/share/wine/nls
  for arch in ${toString arches}; do mkdir $out/lib/wine/$arch; done
  cp "$root"/bin/{wine,wineserver} $out/bin/

  missing=
  for f in ${all "modules"}; do
    found=
    for arch in ${toString arches}; do
      if [ -e "$root/lib/wine/$arch/$f" ]; then cp "$root/lib/wine/$arch/$f" $out/lib/wine/$arch/; found=1; fi
    done
    [ -n "$found" ] || missing="$missing $f"
  done
  for f in ${all "modules64"} ${lib.optionalString enable32Bit (toString base.wow64)}; do
    if [ -e "$root/lib/wine/x86_64-windows/$f" ]; then
      [ -e "$out/lib/wine/x86_64-windows/$f" ] || cp "$root/lib/wine/x86_64-windows/$f" $out/lib/wine/x86_64-windows/
    else missing="$missing $f"; fi
  done
  for f in ${all "unixLibs"}; do cp "$root/lib/wine/x86_64-unix/$f.so" $out/lib/wine/x86_64-unix/ || missing="$missing $f.so"; done
  cp "$root/lib/wine/x86_64-unix/wine" $out/lib/wine/x86_64-unix/
  for f in ${all "dylibs"}; do cp -L "$root/lib/$f" $out/lib/ || missing="$missing $f"; done
  for f in ${all "nls"}; do cp "$root/share/wine/nls/$f.nls" $out/share/wine/nls/ || missing="$missing $f.nls"; done
  cp "$root/share/wine/wine.inf" $out/share/wine/
  if [ -n "$missing" ]; then echo "this Wine doesn't have:$missing" >&2; exit 1; fi
''
