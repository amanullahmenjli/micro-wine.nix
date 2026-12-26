{ config, lib, reg, ... }:

let
  inherit (lib) mkOption types;
  helper = types.mkOptionType { name = "registry helper"; description = "value from a reg.* function"; check = reg.isHelper; merge = lib.mergeEqualOption; };
  # Braces are a folder, all else is a value.
  entry = types.nullOr (types.oneOf [ types.ints.u32 types.str (types.listOf types.str) helper (types.attrsOf entry) ]) // {
    description = "registry folder ({ ... }), text, number, list of texts, or a value from a reg.* function";
  };
in
{
  options.registry = mkOption {
    type = types.submodule {
      options = lib.genAttrs [ "HKLM" "HKCU" "HKCR" ] (name: mkOption {
        type = types.attrsOf entry;
        default = { };
        description = "The registry's ${name}. `\"@\"` is a folder's default value; null leaves an entry out.";
      });
    };
    default = { };
    example = lib.literalExpression ''{ HKCU.Software.Company.Program.Language = "fr"; }'';
    description = "The registry that each run starts with.";
  };

  config.registry = {
    # 32-bit programs look for classes under Wow6432Node
    HKLM.Software.Wow6432Node = lib.mkIf config.wine.enable32Bit { Classes = reg.link "HKLM\\Software\\Classes\\Wow6432Node"; };

    HKLM.System.CurrentControlSet.Control."Session Manager".Environment = lib.mapAttrs (_: lib.mkDefault) {
      ComSpec = reg.expand "%SystemRoot%\\system32\\cmd.exe";
      PATH = reg.expand "%SystemRoot%\\system32;%SystemRoot%";
      PATHEXT = ".COM;.EXE;.BAT;.CMD";
      windir = reg.expand "%SystemRoot%";
      TEMP = reg.expand "%SystemRoot%\\temp";
      TMP = reg.expand "%SystemRoot%\\temp";
    };

    # Wine would add menu entries on the host, and open windows for a crash
    HKCU.Software.Wine.DllOverrides = {
      "winemenubuilder.exe" = lib.mkDefault "";
      "winedbg.exe" = lib.mkDefault "";
    };
  };
}
