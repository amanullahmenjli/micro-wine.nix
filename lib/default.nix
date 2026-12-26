{ pkgs }:

let
  inherit (pkgs) lib;
  reg = import ./reg.nix { inherit lib; };
in
{
  inherit reg;

  # A Windows program as a package. `module` has the options of ../modules, as a set or as a
  # function of { config, lib, pkgs, reg, ... } like any NixOS module.
  mkApp = module:
    (lib.evalModules {
      modules = [ ../modules module ];
      specialArgs = { inherit pkgs reg; };
    }).config.package;
}
