# Windows on the screen: what draws them on the system that the package is for, and what makes them
# look right: Wine's fonts, smooth text, the look of Windows 10's window
# controls, and the screen's full resolution.
{ config, lib, pkgs, ... }:

let
  inherit (lib) mkOption types;
  system = pkgs.stdenv.hostPlatform;
  fontCfg = config.display.fonts;
  fontBundle = pkgs.callPackage ../pkgs/windows-font-bundle.nix {
    windows11-fonts = pkgs.windows11-fonts;
    inherit (fontCfg) sets include exclude;
  };
  fontRegistry = pkgs.callPackage ../pkgs/windows-font-registry.nix { windows11Fonts = fontBundle; };
  windowsFontRegistry = builtins.fromJSON (builtins.readFile "${fontRegistry}/registry.json");
  windowsFontFiles = lib.genAttrs (builtins.attrNames (builtins.readDir "${fontBundle}/share/fonts/truetype")) (
    name: { source = "${fontBundle}/share/fonts/truetype/${name}"; }
  );
  driver =
    # it uses the Mac's own libraries only
    if system.isDarwin then {
      modules = [ "winemac.drv" ];
      registry.HKCU.Software.Wine."Mac Driver".RetinaMode = "y";
    }
    else throw "micro-wine: the \"display\" feature doesn't support ${system.system} yet";

  theme = "windows/resources/themes/aero/aero.msstyles";
  # the colors that this theme has for the system (its [sysmetrics])
  colors = {
    ActiveBorder = "180 180 180"; ActiveTitle = "153 180 209"; AppWorkSpace = "171 171 171"; Background = "0 0 0";
    ButtonAlternateFace = "0 0 0"; ButtonDkShadow = "105 105 105"; ButtonFace = "240 240 240"; ButtonHilight = "255 255 255";
    ButtonLight = "227 227 227"; ButtonShadow = "160 160 160"; ButtonText = "0 0 0"; GradientActiveTitle = "185 209 234";
    GradientInactiveTitle = "215 228 242"; GrayText = "109 109 109"; Hilight = "0 120 215"; HilightText = "255 255 255";
    HotTrackingColor = "0 102 204"; InactiveBorder = "244 247 252"; InactiveTitle = "191 205 219"; InactiveTitleText = "0 0 0";
    InfoText = "0 0 0"; InfoWindow = "255 255 225"; Menu = "240 240 240"; MenuBar = "240 240 240";
    MenuHilight = "0 120 215"; MenuText = "0 0 0"; Scrollbar = "200 200 200"; TitleText = "0 0 0";
    Window = "255 255 255"; WindowFrame = "100 100 100"; WindowText = "0 0 0";
  };

  # Windows' old names of fonts, as in Wine's wine.inf
  charsets = { "Baltic" = 186; "CE" = 238; "CYR" = 204; "Greek" = 161; "TUR" = 162; };
  oldNames = font: lib.mapAttrs' (name: number: lib.nameValuePair "${font} ${name},${toString number}" "${font},${toString number}") charsets;
in
{
  options.display = {
    scale = mkOption {
      type = types.float;
      default = 1.0;
      example = 1.25;
      description = ''
        Multiplies the screen's dots per inch after the Mac's pixel density is read at start
        (96 on a 1× screen, 192 on Retina). Try `1.25` if the UI still feels small on a MacBook.
      '';
    };
    fonts = {
      sets = mkOption {
        type = types.listOf types.str;
        default = [ "default" ];
        example = [
          "default"
          "zh_cn"
        ];
        description = ''
          Which `windows11-fonts` groups to take files from: `default`, `japanese`, `korean`,
          `sea`, `thai`, `zh_cn`, `zh_tw`, `other` (the same names as that package's outputs).
        '';
      };
      include = mkOption {
        type = types.nullOr (types.listOf types.str);
        default = null;
        example = [
          "segoeui.ttf"
          "tahoma.ttf"
          "arial.ttf"
        ];
        description = ''
          When set, only these file names from the chosen `display.fonts.sets` are installed.
          Comparison ignores case. The build fails if a name isn't in any selected set.
        '';
      };
      exclude = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "comic.ttf" "comicbd.ttf" ];
        description = ''
          Font file names to leave out after `display.fonts.sets` and `display.fonts.include`.
          Comparison ignores case.
        '';
      };
    };
  };

  config = lib.mkIf (lib.elem "display" config.features) {
    # (comctl32_v6 is the newer kind of the window controls)
    wine.modules = driver.modules ++ [ "comctl32_v6.dll" "uxtheme.dll" ];
    wine.fonts = true;
    files = lib.mapAttrs' (path: spec: lib.nameValuePair "windows/Fonts/${path}" spec) windowsFontFiles
      // { ${theme}.source = lib.mkDefault (pkgs.callPackage ../pkgs/windows-10-theme.nix { wine = pkgs.callPackage ../pkgs/wine.nix { }; }); };

    registry = lib.mkMerge [
      driver.registry
      {
        HKCU."Control Panel".Colors = lib.mapAttrs (_: lib.mkDefault) colors;
        HKCU."Control Panel".Desktop = lib.mapAttrs (_: lib.mkDefault) {
          # ClearType, with the contrast that Windows has
          FontSmoothing = "2"; FontSmoothingType = 2; FontSmoothingGamma = 1400; FontSmoothingOrientation = 1;
          # 200 %, for a Retina screen; the launcher makes it 100 % (96) where there is none
          LogPixels = 192;
        };
        HKLM.System.CurrentControlSet."Hardware Profiles".Current.Software.Fonts.LogPixels = lib.mkDefault 192;
        HKCU.Software.Microsoft.Windows.CurrentVersion.ThemeManager = lib.mapAttrs (_: lib.mkDefault) {
          ThemeActive = "1"; LoadedBefore = "1"; ColorName = "Blue"; SizeName = "NormalSize";
          DllName = "C:\\${lib.replaceStrings [ "/" ] [ "\\" ] theme}";
        };
        HKLM.Software.Microsoft."Windows NT".CurrentVersion.Fonts = lib.mapAttrs (_: lib.mkDefault) windowsFontRegistry;
        HKLM.Software.Microsoft."Windows NT".CurrentVersion.FontSubstitutes = lib.mapAttrs (_: lib.mkDefault) ({
          # (the first were made of pixels, which can't be smooth or grow with the screen)
          "MS Sans Serif" = "Microsoft Sans Serif";
          "MS Serif" = "Times New Roman";
          "System" = "Tahoma";
          "Courier" = "Courier New";
          "Fixedsys" = "Courier New";
          "Terminal" = "Courier New";
          "Helv" = "Microsoft Sans Serif";
          "Helvetica" = "Arial";
          "MS Shell Dlg" = "Tahoma";
          "MS Shell Dlg 2" = "Segoe UI";
          "Times" = "Times New Roman";
        } // oldNames "Arial" // oldNames "Courier New" // oldNames "Times New Roman");
      }
    ];
  };
}