# Registry values that plain Nix values can't express. They carry a `_type`, so that they aren't
# taken for folders.
{ lib }:

let make = kind: value: { _type = "micro-wine-reg"; inherit kind value; };
in
{
  # text in which programs replace %VARIABLES% (REG_EXPAND_SZ)
  expand = make "expand";
  # bytes, as hexadecimal digits (REG_BINARY)
  binary = make "binary";
  # a 64-bit number (REG_QWORD)
  qword = make "qword";
  # a link to another folder, such as "HKLM\\Software\\Classes" (REG_LINK)
  link = make "link";
  # a value and a folder with the same name
  both = { value, folder }: make "both" { inherit value folder; };

  isHelper = v: lib.isAttrs v && v._type or null == "micro-wine-reg";
}
