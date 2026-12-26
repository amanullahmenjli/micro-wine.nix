# Wine Devel 11.21 for macOS (x86_64, runs on Apple Silicon through Rosetta), the Gcenx build.
# nixpkgs only builds Wine for Linux, so this prebuilt bundle is used as is.
{ lib, stdenvNoCC, fetchurl }:

stdenvNoCC.mkDerivation rec {
  pname = "wine-devel-macos";
  version = "11.21";
  src = fetchurl {
    name = "wine-devel-${version}-macos-x64.tar.xz";
    url = "https://github.com/Gcenx/macOS_Wine_builds/releases/download/${version}/wine-devel-${version}-macos-x64.tar.xz";
    hash = "sha256-mQm0hmV+EKtmxyeTca4fmQNFtZazsbOgzyHyivJPoM4=";
  };
  sourceRoot = ".";
  # keep the bundle byte-identical: stripping or patching would break its code signatures
  dontFixup = true;
  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    mkdir -p $out/Applications $out/bin
    cp -R "Wine Devel.app" $out/Applications/
    # symlinks, not wrapper scripts: winetricks inspects the binaries' architecture with lipo
    for b in "$out/Applications/Wine Devel.app/Contents/Resources/wine/bin/"*; do
      ln -s "$b" "$out/bin/$(basename "$b")"
    done
  '';
  # the folder with bin, lib/wine and share/wine
  passthru.root = "Applications/Wine Devel.app/Contents/Resources/wine";
  meta = {
    description = "Prebuilt Wine for macOS (Gcenx builds)";
    license = lib.licenses.lgpl21Plus;
    platforms = [ "aarch64-darwin" "x86_64-darwin" ];
    mainProgram = "wine";
  };
}
