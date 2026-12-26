{ lib, ... }:

let inherit (lib) mkOption types;
in
{
  options.user = {
    name = mkOption {
      type = types.strMatching "[^/\\\\:*?\"<>|%@]+";
      default = "micro-wine";
      description = "The Windows user: the name that programs see, and that of the folder in C:\\users.";
    };
    fromHost = mkOption {
      type = types.bool;
      default = false;
      description = "Use the name of whoever runs the program instead.";
    };
  };
}
