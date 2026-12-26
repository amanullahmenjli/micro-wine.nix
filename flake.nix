{
  description = "Package Windows programs with Nix so that they run like regular commands, in small temporary Wine environments";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = {
    self,
    nixpkgs,
  }: let
    # Linux needs a Wine package of its own (pkgs/wine.nix is a macOS build), and nixpkgs no longer
    # supports Intel Macs.
    systems = ["aarch64-darwin"];
    forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
  in {
    # micro-wine.lib.${system}.mkApp { ... }
    lib = forAll (pkgs: import ./lib {inherit pkgs;});

    packages = forAll (pkgs: {
      wine = pkgs.callPackage ./pkgs/wine.nix {};
      wine-needs = pkgs.callPackage ./pkgs/wine-needs.nix {wine = pkgs.callPackage ./pkgs/wine.nix {};};
      wine-minimal = pkgs.callPackage ./pkgs/wine-minimal.nix {wine = pkgs.callPackage ./pkgs/wine.nix {};};
    });

    checks = forAll (pkgs:
      import ./tests {
        inherit pkgs;
        microWine = self.lib.${pkgs.stdenv.hostPlatform.system};
      }
      // {inherit (self.packages.${pkgs.stdenv.hostPlatform.system}) wine-minimal;});
  };
}
