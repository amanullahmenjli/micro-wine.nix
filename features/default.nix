# Each other file in here is a feature: something that a program needs and that takes more than a DLL
# of Wine. It is a module that applies when `features` has the file's name.
{ lib, ... }:

let
  names = map (lib.removeSuffix ".nix") (lib.filter (file: file != "default.nix") (lib.attrNames (builtins.readDir ./.)));
in
{
  imports = map (name: ./. + "/${name}.nix") names;

  options.features = lib.mkOption {
    type = lib.types.listOf (lib.types.enum names);
    default = [ ];
    example = [ "display" ];
    description = "What the program needs that takes more than a DLL of Wine. The build says which it lacks.";
  };
}
