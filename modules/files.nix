{ lib, ... }:

let
  inherit (lib) mkOption types;

  # what a `bind` path may start with; the launcher knows the same ones
  variables = [
    "HOME" "XDG_CONFIG_HOME" "XDG_DATA_HOME" "XDG_STATE_HOME" "XDG_CACHE_HOME"
    "XDG_DESKTOP_DIR" "XDG_DOCUMENTS_DIR" "XDG_DOWNLOAD_DIR" "XDG_MUSIC_DIR" "XDG_PICTURES_DIR" "XDG_VIDEOS_DIR"
  ];
  hostPath = types.addCheck types.str (p:
    let m = builtins.match "([$]([A-Z_]+))?/[^$\n\t]+" p;
    in m != null && (builtins.elemAt m 1 == null || lib.elem (builtins.elemAt m 1) variables))
  // { description = "path that starts with / or one of ${lib.concatMapStringsSep ", " (v: "$" + v) variables}"; };

  file = types.submodule {
    options = {
      source = mkOption {
        type = types.nullOr (types.either types.path types.package);
        default = null;
        description = "The file or folder that goes there. By default, the one that is already there through a folder above.";
      };
      mode = mkOption {
        type = types.enum [ "link" "copy" ];
        default = "link";
        description = "`link`: read-only, from the Nix store. `copy`: a new, writable copy at each start.";
      };
      bind = mkOption {
        type = types.nullOr hostPath;
        default = null;
        example = "$XDG_DOCUMENTS_DIR/Report.xls";
        description = "Your own file or folder: the program works on it directly, and it stays. If it doesn't exist, it starts as a copy of what the package has there.";
      };
      type = mkOption {
        type = types.nullOr (types.enum [ "file" "folder" ]);
        default = null;
        description = "What `bind` is, when the package has nothing there that would tell.";
      };
    };
  };
in
{
  options.files = mkOption {
    type = types.attrsOf (types.coercedTo (types.either types.path types.package) (source: { inherit source; }) file);
    default = { };
    example = lib.literalExpression ''
      {
        "app" = ./program;
        "app/settings.ini".mode = "copy";
        "%APPDATA%/Program".bind = "$XDG_CONFIG_HOME/program";
      }
    '';
    description = ''
      What is on the C: drive, by path. The most specific path wins. A path can start with
      %USERPROFILE%, %APPDATA% or %LOCALAPPDATA%.
    '';
  };
}
