{
  description = "Package Windows programs with Nix so that they run like regular commands, in small temporary Wine environments";

  # Same revision as the other projects that use this Wine, so that they share one store path.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/1c872b8c508bbbfebc1b0b74777ff391ce0a574c";

  outputs = { self, nixpkgs }:
    let
      # Linux needs a Wine package of its own (pkgs/wine.nix is a macOS build).
      systems = [ "aarch64-darwin" "x86_64-darwin" ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      # micro-wine.lib.${system}.mkApp { ... }
      lib = forAll (pkgs: import ./lib { inherit pkgs; });

      packages = forAll (pkgs: {
        wine = pkgs.callPackage ./pkgs/wine.nix { };
        wine-minimal = pkgs.callPackage ./pkgs/wine-minimal.nix { wine = pkgs.callPackage ./pkgs/wine.nix { }; };
      });

      checks = forAll (pkgs: import ./tests { inherit pkgs; microWine = self.lib.${pkgs.stdenv.hostPlatform.system}; }
        // { inherit (self.packages.${pkgs.stdenv.hostPlatform.system}) wine-minimal; });
    };
}
