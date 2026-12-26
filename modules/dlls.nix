{ config, lib, ... }:

let
  inherit (lib) mkOption types;
  file = types.either types.path types.package;
  orders = { native = "native"; builtin = "builtin"; disabled = ""; };

  # Where Windows programs meet the operating system: only Wine's own can work.
  core = [ "ntdll" "kernel32" "kernelbase" "user32" "gdi32" "win32u" "wow64" "wow64cpu" "wow64win" ];
  plain = name: lib.removeSuffix ".dll" (lib.toLower name);
in
{
  options.dlls = mkOption {
    type = types.attrsOf (types.either (types.enum (lib.attrNames orders)) (types.coercedTo file lib.singleton (types.nonEmptyListOf file)));
    default = { };
    example = lib.literalExpression ''
      {
        gdiplus = [ ./x64/gdiplus.dll ./x86/gdiplus.dll ];
        mscoree = "native";
      }
    '';
    description = ''
      Which version of a DLL to use, by its name. A file (or one for 64 and one for 32 bits) is put in
      Windows' system folder and used instead of Wine's. "native": one that isn't Wine's, from `files`.
      "builtin": Wine's, even if there is another. "disabled": none.
    '';
  };

  options.without = mkOption {
    type = types.attrsOf (types.strMatching "(.|\n)*[^[:space:]](.|\n)*");
    default = { };
    example = { "ddraw.dll" = "only for drawing on DirectDraw surfaces"; };
    description = ''
      What the program refers to and can do without, each with the reason. Without an entry here, the
      build fails for what isn't there; it also fails for an entry that nothing misses.
    '';
  };

  config.registry.HKCU.Software.Wine.DllOverrides = lib.mkMerge (lib.mapAttrsToList (name: value:
    let order = if lib.isString value then orders.${value} else orders.native;
    in
    lib.throwIf (value != "builtin" && lib.elem (plain name) core)
      "micro-wine: dlls.\"${name}\" can't work: ${plain name} is a part of Windows' core, which has to be Wine's"
      # the second is for a DLL that is loaded by a path outside of the system folder, as from winsxs
      { ${plain name} = order; "*${plain name}" = order; }
  ) config.dlls);
}
