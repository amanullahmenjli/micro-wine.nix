# What each file of a Wine needs of the others, as JSON.
{ runCommandLocal, python3Minimal, rizin, wine }:

runCommandLocal "wine-needs-${wine.version}.json" { nativeBuildInputs = [ python3Minimal rizin ]; } ''
  HOME=$TMPDIR python3 -I ${../runtime}/wine_needs.py "${wine}/${wine.root}" > $out
''
