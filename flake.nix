{
  description = "Package Windows programs with Nix so that they run like regular commands, in small temporary Wine environments";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  # Until windows11-fonts lands in nixpkgs: github:NixOS/nixpkgs/pull/588621
  inputs.nixpkgs-windows-fonts.url = "github:NixOS/nixpkgs/9e62830bec315e451f28536672fe44e136bdae46";

  outputs = {
    self,
    nixpkgs,
    nixpkgs-windows-fonts,
  }: let
    # Linux needs a Wine package of its own (pkgs/wine.nix is a macOS build), and nixpkgs no longer
    # supports Intel Macs.
    systems = ["aarch64-darwin"];
    pkgsFor = system:
      let
        allowUnfree = { allowUnfree = true; };
        base = import nixpkgs {
          inherit system;
          config = allowUnfree;
        };
        fonts = import nixpkgs-windows-fonts {
          inherit system;
          config = allowUnfree;
        };
      in
      base.extend (_: prev: {
        inherit (fonts) windows11-fonts;
      });
    forAll = f: nixpkgs.lib.genAttrs systems (system: f (pkgsFor system));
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
