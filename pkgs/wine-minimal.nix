# The parts of Wine that a command-line program needs, copied so that the full Wine isn't kept.
#   modules     Windows files (DLLs, programs, drivers), taken for 32 and 64 bits where Wine has both
#   modules64   the same, for 64 bits only
#   unixLibs    Wine's libraries on the Unix side (without .so)
#   dylibs      macOS libraries that those load
{ lib, runCommandLocal, wine
, modules ? [ ], modules64 ? [ ], unixLibs ? [ ], dylibs ? [ ], nls ? [ ]
}:

let
  base = import ./wine-base.nix;
  all = name: extra: lib.escapeShellArgs (lib.unique (base.${name} ++ extra));
in
runCommandLocal "wine-minimal-${wine.version}"
{
  passthru = { root = ""; inherit (wine) version; full = wine; };
  meta = wine.meta // { description = "The parts of Wine that small programs need"; };
} ''
  root=${lib.escapeShellArg "${wine}/${wine.root}"}
  mkdir -p $out/bin $out/lib/wine/{x86_64-unix,x86_64-windows,i386-windows} $out/share/wine/nls
  cp "$root"/bin/{wine,wineserver} $out/bin/

  missing=
  for f in ${all "modules" modules}; do
    found=
    for arch in x86_64-windows i386-windows; do
      if [ -e "$root/lib/wine/$arch/$f" ]; then cp "$root/lib/wine/$arch/$f" $out/lib/wine/$arch/; found=1; fi
    done
    [ -n "$found" ] || missing="$missing $f"
  done
  for f in ${all "modules64" modules64}; do
    if [ -e "$root/lib/wine/x86_64-windows/$f" ]; then
      [ -e "$out/lib/wine/x86_64-windows/$f" ] || cp "$root/lib/wine/x86_64-windows/$f" $out/lib/wine/x86_64-windows/
    else missing="$missing $f"; fi
  done
  for f in ${all "unixLibs" unixLibs}; do cp "$root/lib/wine/x86_64-unix/$f.so" $out/lib/wine/x86_64-unix/ || missing="$missing $f.so"; done
  cp "$root/lib/wine/x86_64-unix/wine" $out/lib/wine/x86_64-unix/
  for f in ${all "dylibs" dylibs}; do cp -L "$root/lib/$f" $out/lib/ || missing="$missing $f"; done
  for f in ${all "nls" nls}; do cp "$root/share/wine/nls/$f.nls" $out/share/wine/nls/ || missing="$missing $f.nls"; done
  cp "$root/share/wine/wine.inf" $out/share/wine/
  if [ -n "$missing" ]; then echo "this Wine doesn't have:$missing" >&2; exit 1; fi
''
