{ config, lib, pkgs, ... }:

let
  inherit (lib) mkOption types;
  full = pkgs.callPackage ../pkgs/wine.nix { };
  list = description: mkOption { type = types.listOf types.str; default = [ ]; inherit description; };
in
{
  options.wine = {
    full = mkOption { type = types.bool; default = false; description = "Use all of Wine instead of the parts that are needed."; };
    enable32Bit = mkOption { type = types.bool; default = config.wine.full; defaultText = "wine.full"; description = "Run 32-bit programs too."; };
    modules = list "More Windows files from Wine (DLLs, programs), also in 32 bits with `enable32Bit`.";
    modules64 = list "More Windows files from Wine, only in 64 bits.";
    com = list "DLLs of Wine to register, for programs that look components up in the registry (COM).";
    nls = list "More of Wine's language tables, without `.nls`.";
    fonts = mkOption { type = types.bool; default = false; description = "Wine's own fonts, for programs that draw text. The \"display\" feature has them."; };
    package = mkOption {
      type = types.package;
      description = "The Wine to use.";
      default = if config.wine.full then full else pkgs.callPackage ../pkgs/wine-minimal.nix {
        wine = full;
        inherit (config.wine) enable32Bit;
        parts = { inherit (config.wine) modules modules64 nls fonts; };
      };
      defaultText = "a small Wine with what the other options ask for";
    };
    fullPath = mkOption { type = types.str; internal = true; readOnly = true; description = "The same for all of Wine."; };
    path = mkOption { type = types.str; internal = true; readOnly = true; description = "The folder with Wine's bin, lib and share."; };
  };

  # Wine's Windows files are files like any other: a package can add to them or replace one.
  config.files = {
    "windows/system32".source = lib.mkDefault "${config.wine.path}/lib/wine/x86_64-windows";
    "windows/syswow64" = lib.mkIf config.wine.enable32Bit { source = lib.mkDefault "${config.wine.path}/lib/wine/i386-windows"; };
  };
  config.wine.modules = config.wine.com;
  # what any Windows has: how COM passes its own interfaces on, and the providers of cryptography
  config.wine.com = [ "ole32.dll" "oleaut32.dll" "rsaenh.dll" ];
  # Wine starts batch files with these
  config.wine.modules64 = lib.mkIf (builtins.match ".*[.]([bB][aA][tT]|[cC][mM][dD])" config.program != null) [ "start.exe" "cmd.exe" ];
  # sound codecs (.acm) are found through Drivers32, under the names that Wine's wine.inf gives them
  config.registry.HKLM.Software.Microsoft."Windows NT".CurrentVersion.Drivers32 = let
    names = { "imaadp32.acm" = "imaadpcm"; "msadp32.acm" = "msadpcm"; "msg711.acm" = "msg711"; "l3codeca.acm" = "l3acm"; "msgsm32.acm" = "msgsm610"; };
    codecs = lib.filter (name: lib.hasSuffix ".acm" name) (map lib.toLower (config.wine.modules ++ config.wine.modules64));
  in lib.listToAttrs (map (name: lib.nameValuePair "msacm.${names.${name} or (lib.removeSuffix ".acm" name)}" name) codecs);
  config.wine.fullPath = let wine = config.wine.package.full or config.wine.package; in lib.removeSuffix "/" "${wine}/${wine.root or ""}";
  config.wine.path = lib.removeSuffix "/" "${config.wine.package}/${config.wine.package.root or ""}";
}
