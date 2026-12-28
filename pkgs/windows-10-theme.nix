# The look of Windows 10's window controls, in the form that Wine reads. It is the theme of the
# Vibranium11 project, which gives Windows 11 the look of Windows 10.
{ lib, stdenvNoCC, fetchurl, python3, unzip, wine }:

stdenvNoCC.mkDerivation rec {
  pname = "windows-10-theme";
  version = "1.1";
  src = fetchurl {
    url = "https://github.com/Sand216/Vibranium11/releases/download/${version}/Vibranium11.zip";
    hash = "sha256-ygvlihU+UKeZQnFL9clMnDsT/e85condS/ixYqXTQWo=";
  };
  nativeBuildInputs = [ python3 unzip ];
  dontUnpack = true;
  dontConfigure = true;
  dontFixup = true;
  buildPhase = ''
    unzip -q $src Vibranium11/aero.msstyles
    python3 -I ${../runtime}/theme.py Vibranium11/aero.msstyles "${wine}/${wine.root}/lib/wine/x86_64-windows/uxtheme.dll" $out
  '';
  dontInstall = true;
  meta.description = "The look of Windows 10's window controls, for Wine";
}
