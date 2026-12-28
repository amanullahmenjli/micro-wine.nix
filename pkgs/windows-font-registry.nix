# HKLM\...\Fonts values for a windows11-fonts output (see runtime/font_registry.py).
{
  runCommandLocal,
  python3Packages,
  windows11Fonts,
}:

runCommandLocal "micro-wine-font-registry" {
  nativeBuildInputs = [
    (python3Packages.python.withPackages (ps: [ ps.fonttools ]))
  ];
} ''
  mkdir -p "$out"
  python3 -I ${../runtime}/font_registry.py ${windows11Fonts}/share/fonts/truetype > "$out/registry.json"
''