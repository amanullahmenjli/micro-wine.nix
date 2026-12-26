# micro-wine.nix

Packages Windows programs with Nix so that they run like regular commands. Each run gets a small
Wine folder of its own, made of links into the Nix store, and deletes it at the end.

```nix
{
  inputs.micro-wine.url = "git+file:///path/to/micro-wine.nix";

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
off. It needs a Mac with Apple Silicon and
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
| `dlls` | which version of a DLL to use |
| `user.name` | the Windows user (default `micro-wine`) |
| `user.fromHost` | use the name of whoever runs it instead |
| `wine.enable32Bit` | run 32-bit programs (15 MB more); the build says so when `program` is one |
| `wine.modules`, `wine.modules64`, `wine.unixLibs`, `wine.dylibs`, `wine.nls` | more parts of Wine, such as `"cmd.exe"` for a program that runs commands |
| `wine.com` | DLLs of Wine whose COM classes to register |
| `wine.full` | all of Wine |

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
- The build can't tell whether the DLL works, only what it needs; see below.

## What the build checks

The build reads the program, the DLLs next to it that it uses and those in `dlls`, and warns about

- DLLs that they can't start without, or that they load later, and that aren't there;
- functions that they need and that a DLL doesn't have;
- other DLLs and COM classes of Windows whose names or numbers are in the file and that aren't there.
  The program may use those, or never.

That includes the functions that .NET programs call. `wine.com = [ "msxml3.dll" ];` adds a DLL of Wine
and registers its COM classes. Nix shows the warnings when it builds the package, not when it has it
already.

What a program puts together while it runs shows only then:

```sh
nix run .#program.learn     # runs the program, then lists what it asked for in vain
```

It lists DLLs, COM classes, and type libraries, for the parts of the program that you used. Settings
that it doesn't find in the registry aren't listed.

## When it doesn't work

- `nix build .#program.template` makes what each run starts from: the C: drive in
  `result/prefix/drive_c`, the registry in `result/prefix/*.reg`.
- `WINEDEBUG=+loaddll program` shows Wine's messages, such as a file that the small Wine lacks.

## Tests

`nix flake check`
