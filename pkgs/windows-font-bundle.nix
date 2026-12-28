# A single share/fonts/truetype tree from chosen windows11-fonts outputs and file filters.
{
  lib,
  runCommandLocal,
  windows11-fonts,
  sets,
  include ? null,
  exclude ? [ ],
}:

let
  knownSets = [
    "default"
    "japanese"
    "korean"
    "sea"
    "thai"
    "zh_cn"
    "zh_tw"
    "other"
  ];
  bad = lib.filter (set: !(lib.elem set knownSets)) sets;
  sources =
    lib.foldl'
      (acc: set:
        let
          root = "${windows11-fonts.${set}}/share/fonts/truetype";
        in
        acc // lib.genAttrs (lib.attrNames (builtins.readDir root)) (_: root))
      { }
      sets;
  allNames = lib.unique (lib.sort (a: b: lib.toLower a < lib.toLower b) (lib.attrNames sources));
  byLower = lib.listToAttrs (map (name: lib.nameValuePair (lib.toLower name) name) allNames);
  pickInclude =
    if include == null then
      allNames
    else
      map (
        name:
          if builtins.hasAttr (lib.toLower name) byLower then
            byLower.${lib.toLower name}
          else
            throw "micro-wine: display.fonts.include has \"${name}\", which isn't in display.fonts.sets"
      ) include;
  excludeLower = map lib.toLower exclude;
  chosen = lib.filter (name: !(lib.elem (lib.toLower name) excludeLower)) pickInclude;
in
assert bad == [ ] || throw "micro-wine: display.fonts.sets has unknown names: ${lib.concatStringsSep ", " bad}";
assert chosen != [ ] || throw "micro-wine: display.fonts chose no font files (sets, include and exclude)";
runCommandLocal "micro-wine-windows-fonts" { } ''
  mkdir -p "$out/share/fonts/truetype"
  ${lib.concatMapStrings (
    name: ''
      ln -s "${sources.${name}}/${name}" "$out/share/fonts/truetype/${name}"
    ''
  ) chosen}
''