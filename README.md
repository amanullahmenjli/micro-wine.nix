# micro-wine.nix

Packages Windows programs with Nix so that they run like regular commands. Each run gets a small
Wine folder of its own, made of links into the Nix store, and deletes it at the end.

```nix
{
  inputs.micro-wine.url = "git+https://codeberg.org/amanullahmenjli/micro-wine.nix";

  outputs = { micro-wine, ... }: {
    packages.aarch64-darwin.default = micro-wine.lib.aarch64-darwin.mkApp {
      pname = "program";
      version = "1.0";
      program = "app/Program.exe";
      files = {
        "app" = ./program;
        "app/Report.xls".bind = "$XDG_DOCUMENTS_DIR/Program/Report.xls";
      };
      registry.HKCU.Software.Company.Program.Language = "fr";
    };
  };
}
```

Arguments, input, output, exit codes and Ctrl-C work as for any command, and Wine's own messages are
off. The program sees only its C: drive: there is no Z: with the rest of the Mac, so your files reach
it through `files` (`bind`). It starts in its own folder, as on Windows, so it finds the files that it
opens without a path; for that, the build makes that folder a real one, of links to its files (or
`C:\` when the folder is one of yours). It needs a Mac with Apple Silicon and
Rosetta for now.

## Options

`mkApp` takes a set, or a function of `{ config, lib, pkgs, reg, ... }` like a NixOS module; `imports`
works too.

| Option | |
|---|---|
| `pname`, `version`, `meta` | of the package |
| `executableName` | name of the command (default `pname`) |
| `program` | what to start, as a path on the C: drive |
| `files` | what is on the C: drive |
| `registry` | the registry that each run starts with |
| `features` | [what takes more than a DLL of Wine](#features), such as `"display"` |
| `dlls` | which version of a DLL to use |
| `without` | what the program refers to and can do without, [with the reason](#what-the-build-checks) |
| `user.name` | the Windows user (default `micro-wine`) |
| `user.fromHost` | use the name of whoever runs it instead |
| `wine.enable32Bit` | run 32-bit programs (36 MB more); the build says so when `program` is one |
| `wine.modules`, `wine.modules64`, `wine.nls` | more parts of Wine, such as `"cmd.exe"` for a program that runs commands. What they need comes with them |
| `wine.com` | DLLs of Wine whose COM classes to register |
| `wine.fonts` | Wine's own fonts, for programs that draw text without a window (`"display"` has them) |
| `wine.full` | all of Wine |
| `display.fonts.sets` | with `"display"`: which `windows11-fonts` groups (default: `[ "default" ]`) |
| `display.fonts.include` | only these `.ttf`/`.ttc` names from those groups (default: all of them) |
| `display.fonts.exclude` | names to leave out |
| `display.scale` | multiply DPI after Retina detection (`1.25` if the UI feels small) |

### features

What a program needs and what takes more than a DLL: other files, settings, libraries of the system.
The name says what the program needs, and the package gets what does that on the system it is for.

| | |
|---|---|
| `"display"` | windows on the screen (size depends on fonts; see below) |

`features = [ "display" ];` has the driver that draws windows (Mac only, for now), fonts, smooth text
(ClearType), Microsoft's fonts from nixpkgs [`windows11-fonts`](https://github.com/NixOS/nixpkgs/pull/588621)
(unfree: `allowUnfree` is on in the micro-wine flake), the look of Windows 10's window controls, and sharp
windows on Retina screens. By default only the `default` group is installed (~70 MB of fonts). The groups
match that package's outputs: `default`, `japanese`, `korean`, `sea`, `thai`, `zh_cn`, `zh_tw`, `other`.

```nix
features = [ "display" ];
display.fonts.sets = [ "default" "zh_cn" ];
display.fonts.include = [
  "segoeui.ttf" "segoeuib.ttf" "segoeuii.ttf" "segoeuisl.ttf" "seguisb.ttf"
  "tahoma.ttf" "tahomabd.ttf" "micross.ttf" "arial.ttf"
  "msyh.ttc" "msyhbd.ttc"
];
display.fonts.exclude = [ "comic.ttf" ];
``` Only programs that
say that they support it are sharp there; others are enlarged, as in Windows. To make a program draw at
full resolution though it doesn't say so (some then get their sizes wrong):

```nix
registry.HKLM.Software.Microsoft."Windows NT".CurrentVersion."Image File Execution Options"."Program.exe".dpiAwareness = 1;
```

The look is a theme of Windows 10, which the build rewrites in the form of Windows XP's: Wine reads only
that one. `runtime/theme.py` does it, and has been tried with this theme only. For Wine's own look
(the system's colors stay those of Windows 10), pass a function to `mkApp`, `{ config, ... }: { ... }`, with:

```nix
files."windows/resources/themes/aero/aero.msstyles".source = "${config.wine.path}/lib/wine/x86_64-windows/aero.msstyles";
wine.modules = [ "aero.msstyles" ];
```

Each file in `features/` is one: a module that applies when `features` has its name.

### files

| | | After the run |
|---|---|---|
| `"app" = ./folder;` | read-only link | |
| `"app/x.ini".mode = "copy";` | new, writable copy at each start | deleted |
| `"app/x.xls".bind = "$HOME/x.xls";` | your own file or folder | stays |

- The most specific path wins. Without a `source`, it's the file that the folder above has there.
- A folder in which something is overridden is itself writable: the program can add files, for one run.
- Paths can start with `%USERPROFILE%`, `%APPDATA%` or `%LOCALAPPDATA%`. Case doesn't matter.
- `bind` starts with `/`, `$HOME`, `$XDG_{CONFIG,DATA,STATE,CACHE}_HOME` or
  `$XDG_{DESKTOP,DOCUMENTS,DOWNLOAD,MUSIC,PICTURES,VIDEOS}_DIR`. If the package has something at that
  path, yours starts as a copy of it; otherwise add `type = "file"` or `type = "folder"`.
- A bound file is a link, so the program works on yours directly. If it saves by putting another file
  in its place, yours is updated when the program ends. A bound folder doesn't have that delay.

### registry

`HKLM`, `HKCU` and `HKCR`. Braces are a folder, anything else is a value: text, a number (DWORD) or a
list of texts. `"@"` is a folder's default value, and null leaves an entry out.

Other types come from `reg`, an argument of the module and `micro-wine.lib.${system}.reg`:

| | |
|---|---|
| `reg.expand "%TEMP%\\x"` | text with variables |
| `reg.binary "de ad"` | bytes |
| `reg.qword 5` | 64-bit number |
| `reg.link "HKLM\\Software\\X"` | link to another folder |
| `reg.both { value = "x"; folder = { }; }` | a value and a folder with the same name |

Values end up in the Nix store, which everyone on the machine can read: no passwords.

### dlls

By name, without `.dll`:

| | |
|---|---|
| `dlls.gdiplus = ./gdiplus.dll;` | this file, instead of Wine's |
| `dlls.gdiplus = [ ./x64.dll ./x86.dll ];` | the same for 64-bit and 32-bit programs; the build sees which is which |
| `dlls.mscoree = "native";` | one that isn't Wine's, which `files` puts there |
| `dlls.mscoree = "builtin";` | Wine's, even if there is another |
| `dlls.mscoree = "disabled";` | none |

- This is for DLLs of Windows. A program finds the ones next to it by itself.
- Not every DLL works in Wine. Those of Windows' core (`kernel32`, `user32`, ...) and those that need
  a driver can't; the build refuses the former. One that has to be registered needs its registry
  entries too.
- The build can't tell whether the DLL works, only [what it needs](#what-the-build-checks).

## What the build checks

**The build fails if something that a package needs isn't there.** It reads every program and DLL on
the C: drive that isn't Wine's, and looks for

- DLLs that they need to start, load later, or load in their code (found with rizin, by the calls that
  do so), and the functions that they and .NET programs call;
- DLLs and COM classes of Windows that a file names without the code saying what for;
- the `"display"` feature, for programs that have windows, and 32-bit support for one that needs it.

It prints what is missing, who needs it, and the lines that add it:

```
micro-wine: what the program needs isn't all there:
  dsound.dll: add to wine.modules
      loaded in the code: app/player.dll
To add what there is:
  wine.modules = [ "dsound.dll" ];
```

A program can name what it never uses. Say so, with the reason:

```nix
without."dsound.dll" = "it plays no sound here";
without."gdi32.dll!AlphaBlend" = "declared in the wrong DLL, never called";
```

The build also fails for an entry that nothing misses, so the list stays true.

`wine.com = [ "msxml3.dll" ];` adds a DLL of Wine and registers its COM classes. What DLLs of Wine need
in turn always comes with them.

What it can't tell, it warns about: code that loads a DLL by a name that isn't in the file, and a
program that is one of your own files (`bind`). It doesn't check which .NET assemblies a program needs,
or whether a DLL does what it should.

## When it doesn't work

- `nix build .#program.template` makes what each run starts from: the C: drive in
  `result/prefix/drive_c`, the registry in `result/prefix/*.reg`.
- `WINEDEBUG=+loaddll program` shows Wine's messages, such as a file that the small Wine lacks.

## Tests

`nix flake check`
