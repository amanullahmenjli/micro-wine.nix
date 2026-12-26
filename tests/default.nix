# Each check builds packages around programs that come with Wine (cmd, reg) and runs them.
{ pkgs, microWine }:

let
  inherit (pkgs) lib;
  inherit (microWine) reg;
  cmd = module: microWine.mkApp { imports = [ module ]; pname = lib.mkDefault "cmd"; version = "1"; program = lib.mkDefault "windows/system32/cmd.exe"; wine.modules = [ "cmd.exe" "reg.exe" ]; };

  test = name: packages: script: pkgs.runCommandLocal "micro-wine-test-${name}" { nativeBuildInputs = packages; } ''
    export HOME=$PWD/home TMPDIR=$PWD/tmp; mkdir home tmp
    servers() { ls "/tmp/.wine-$(id -u)" 2>/dev/null | sort; }
    is() { # <what> <expected> <got>
      if [ "$2" = "$3" ]; then echo "ok: $1"; else printf 'FAILED: %s\nexpected: %q\ngot:      %q\n' "$1" "$2" "$3" >&2; exit 1; fi
    }
    text() { tr -d '\r' | sed 's/ *$//'; }
    ${script}
    is "no Wine folder is left" "" "$(ls -A tmp)"
    touch $out
  '';

  # a package that must not build, with a message that has these words
  refuses = name: words: module: pkgs.runCommandLocal "micro-wine-test-${name}" { failed = pkgs.testers.testBuildFailure (cmd module).template; } ''
    grep -F ${lib.escapeShellArg words} $failed/testBuildFailure.log
    touch $out
  '';
in
{
  process = test "process" [ (cmd { }) pkgs.python3Minimal ] ''
    is "output" hello "$(cmd /c echo hello | text)"
    is "nothing on stderr" "" "$(cmd /c echo hello 2>&1 >/dev/null)"
    is "standard error" oops "$(cmd /c 'echo oops>&2' 2>&1 >/dev/null | text)"
    is "input" "got b" "$(echo b | cmd /c 'set /p A= & call echo got %A%' | text | sed 's/^ //')"
    for pair in 0:0 7:7 255:255 256:1; do
      code=0; cmd /c exit ''${pair%:*} || code=$?
      is "exit code ''${pair%:*}" ''${pair#*:} $code
    done
    is "arguments stay apart" '"a b" c\d' "$(cmd /c echo 'a b' 'c\d' | text)"
    is "the current folder is the host's" "Z:$(pwd -P | tr / '\\')" "$(cmd /c cd | text)"
    is "the environment is passed on" yes "$(FROM_HOST=yes cmd /c 'echo %FROM_HOST%' | text)"
    is "a WINEPREFIX of the host isn't used" "" "$(WINEPREFIX=$PWD/other WINEARCH=win32 cmd /c echo hi >/dev/null; ls -d other 2>/dev/null)"

    for i in 1 2 3 4; do cmd /c echo $i > out$i & done; wait
    is "four at once" "1 2 3 4" "$(cat out? | text | xargs)"

    before=$(servers)
    mkfifo never; sleep 60 > never &
    for signal in TERM:143 HUP:129; do
      cmd /c 'set /p A=' < never > /dev/null 2>&1 & pid=$!; sleep 5
      SECONDS=0; kill -''${signal%:*} $pid; code=0; wait $pid || code=$?
      is "SIG''${signal%:*} ends it" ''${signal#*:} $code
      is "soon" yes "$([ $SECONDS -lt 10 ] && echo yes)"
    done
    # Ctrl-C reaches all processes of the terminal's group (and a shell's background jobs ignore it)
    is "Ctrl-C ends it" 130 "$(python3 -c '
import os, signal, subprocess, time
p = subprocess.Popen(["cmd", "/c", "set /p A="], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, start_new_session=True)
time.sleep(5); os.killpg(p.pid, signal.SIGINT); print(p.wait(10))')"
    is "and its Wine server's folder" "$before" "$(servers)"
  '';

  user = test "user" [ (cmd { }) (cmd { pname = "named"; user.name = "Jean D'Arc"; }) (cmd { pname = "host"; user.fromHost = true; files."%APPDATA%/x.txt" = ./app/Read.txt; }) ] ''
    is "default" 'micro-wine C:\users\micro-wine C:\users\micro-wine\AppData\Roaming' "$(cmd /c 'echo %USERNAME% %USERPROFILE% %APPDATA%' | text)"
    is "custom" "Jean D'Arc C:\\users\\Jean D'Arc" "$(named /c 'echo %USERNAME% %USERPROFILE%' | text)"
    is "host" "$(id -un) C:\\users\\$(id -un)" "$(host /c 'echo %USERNAME% %USERPROFILE%' | text)"
    is "files in the host user's folder" "from the package" "$(host /c 'type %APPDATA%\x.txt' | text)"
    is "temp folder" exists "$(cmd /c 'if exist %TEMP%\. echo exists' | text)"
  '';

  files = test "files" [
    (cmd {
      files = {
        "app" = ./app;
        "app/Report.xls".mode = "copy";
        "app/data/two.txt" = ./app/Read.txt; # in another case than the folder's
        "copied" = { source = ./app; mode = "copy"; };
        "copied/Data".source = ./app/Data;
      };
    })
    (microWine.mkApp { pname = "bat"; version = "1"; program = "app/run.bat"; files."app" = ./app; })
  ] ''
    is "a linked file" "from the package" "$(cmd /c 'type c:\app\read.txt' | text)"
    is "a linked file can't be changed" "from the package" "$(cmd /c 'echo x>c:\app\Read.txt & type c:\app\Read.txt' 2>/dev/null | text)"
    is "a copied file can" changed "$(cmd /c 'echo changed>c:\app\Report.xls & type c:\app\Report.xls' | text)"
    is "for one run" "first version" "$(cmd /c 'type c:\app\Report.xls' | text)"
    is "the most specific path wins" "from the package" "$(cmd /c 'type c:\app\Data\two.txt' | text)"
    is "its neighbours stay" data "$(cmd /c 'type c:\app\Data\one.txt' | text)"
    is "and aren't doubled" "one.txt two.txt" "$(cmd /c 'dir /b c:\app\Data' | text | xargs)"
    is "a copied folder" new "$(cmd /c 'echo new>c:\copied\new.txt & type c:\copied\new.txt' | text)"
    is "a link in a copied folder" data "$(cmd /c 'echo x>c:\copied\Data\one.txt & type c:\copied\Data\one.txt' 2>/dev/null | text)"
    is "a program from files" "script a b" "$(bat a b | text)"
  '';

  registry = test "registry" [
    (cmd {
      registry = {
        HKCU.Software.Test = {
          Text = ''C:\a "b" é'';
          Number = 42;
          List = [ "one" "two" ];
          Expand = reg.expand "%SystemRoot%\\x";
          Bytes = reg.binary "de ad be ef";
          Big = reg.qword 5;
          "@" = "default";
          Empty = { };
          Theme = reg.both { value = "dark"; folder.Colour = "black"; };
          Sub."With.Dot".Last = "44";
          Gone = null;
        };
        HKLM.SOFTWARE.Test.A = "machine"; # in another case than micro-wine's own Software
        HKCR.".tst"."@" = "test";
        HKLM.Software.Classes.Wow6432Node.CLSID.x."@" = "class";
      };
      wine.enable32Bit = true;
    })
  ] ''
    value() { cmd /c "reg query $1 /v $2" | text | sed -n "s/^ *$2 *REG_/REG_/p" | sed 's/  */ /g'; }
    default() { cmd /c "reg query $1 /ve" | text | sed -n 's/.*REG_SZ *//p'; }
    is text 'REG_SZ C:\a "b"' "$(value 'HKCU\Software\Test' Text | cut -c1-15)"
    is number "REG_DWORD 0x2a" "$(value 'HKCU\Software\Test' Number)"
    is list 'REG_MULTI_SZ one\0two' "$(value 'HKCU\Software\Test' List)"
    is expand 'REG_EXPAND_SZ %SystemRoot%\x' "$(value 'HKCU\Software\Test' Expand)"
    is bytes "REG_BINARY DEADBEEF" "$(value 'HKCU\Software\Test' Bytes)"
    is "64-bit number" REG_QWORD "$(value 'HKCU\Software\Test' Big | cut -d' ' -f1)" # (reg doesn't show its value)
    is "64-bit number, in the file" '"b"=hex(b):05,00,00,00,00,00,00,00' "$(grep '^"b"' ${(cmd { registry.HKCU.a.b = reg.qword 5; }).template}/prefix/user.reg)"
    is "default value" default "$(default 'HKCU\Software\Test')"
    is "a value and a folder, value" "REG_SZ dark" "$(value 'HKCU\Software\Test' Theme)"
    is "a value and a folder, folder" "REG_SZ black" "$(value 'HKCU\Software\Test\Theme' Colour)"
    is "a name with a dot" "REG_SZ 44" "$(value 'HKCU\Software\Test\Sub\With.Dot' Last)"
    is "an empty folder" 0 "$(cmd /c 'reg query HKCU\Software\Test\Empty' >/dev/null; echo $?)"
    is "null" 1 "$(cmd /c 'reg query HKCU\Software\Test /v Gone' >/dev/null 2>&1 || echo $?)"
    is "names in another case" "REG_SZ machine" "$(value 'HKLM\Software\Test' A)"
    is "HKCR" test "$(default 'HKLM\Software\Classes\.tst')"
    is "classes for 32-bit programs" class "$(default 'HKLM\Software\Wow6432Node\Classes\CLSID\x')"
    is "é is kept" 1 "$(grep -c '\\x00e9' ${(cmd { registry.HKCU.a.b = "é"; }).template}/prefix/user.reg)"
  '';

  bind = test "bind" [
    (cmd {
      files = {
        "app" = ./app;
        "app/Report.xls".bind = "$XDG_DOCUMENTS_DIR/My App/Report.xls";
        "app/new.txt" = { bind = "$HOME/new.txt"; type = "file"; };
        "%APPDATA%/App" = { bind = "$XDG_CONFIG_HOME/app"; type = "folder"; };
        "app/Data".bind = "$XDG_DATA_HOME/app";
      };
    })
  ] ''
    report="home/Documents/My App/Report.xls"
    cmd /c 'type c:\app\Report.xls' >/dev/null
    is "a file starts as the package's" "first version" "$(text < "$report")"
    is "a folder too" "one.txt two.txt" "$(ls home/.local/share/app | xargs)"
    is "a folder that the package doesn't have" yes "$([ -d home/.config/app ] && echo yes)"
    is "a new file isn't made up" no "$([ -e home/new.txt ] || echo no)"
    is "nor shown to the program" missing "$(cmd /c 'if exist c:\app\new.txt (echo exists) else echo missing' | text)"

    sleep 20 | cmd /c 'echo written>c:\app\Report.xls & echo created>c:\app\new.txt & set /p A=' >/dev/null 2>&1 & sleep 6
    is "a file changes at once" written "$(text < "$report")"
    is "and appears at once" created "$(text < home/new.txt)"
    wait
    is "and is there in the next run" written "$(cmd /c 'type c:\app\Report.xls' | text)"

    cmd /c 'echo setting>%APPDATA%\App\a.ini & echo x>c:\app\Data\three.txt'
    is "files in bound folders" "setting x" "$(cat home/.config/app/a.ini home/.local/share/app/three.txt | text | xargs)"

    cmd /c 'echo replaced>c:\t.txt & move /y c:\t.txt c:\app\Report.xls' >/dev/null
    is "a program that replaces the file" replaced "$(text < "$report")"
    cmd /c 'echo again>c:\t.txt & move /y c:\t.txt c:\app\Report.xls >nul & exit 3' || true
    is "also when it fails" again "$(text < "$report")"
    cmd /c 'move c:\app\new.txt c:\elsewhere.txt' >/dev/null
    is "moving it away does" no "$([ -e home/new.txt ] || echo no)"
    cmd /c 'del c:\app\Report.xls'
    is "deleting deletes" no "$([ -e "$report" ] || echo no)"
    cmd /c 'type c:\app\Report.xls' >/dev/null
    is "and it starts anew" "first version" "$(text < "$report")"
    cmd /c 'del c:\app\Report.xls & echo anew>c:\app\Report.xls'
    is "deleting and making it again" anew "$(text < "$report")"
    is "no temporary files" "" "$(find home -name '*micro-wine*')"

    chmod a-w "home/Documents/My App"
    cmd /c 'echo unsaved>c:\t.txt & move /y c:\t.txt c:\app\Report.xls' >/dev/null 2>err
    is "what can't be saved is kept" unsaved "$(text < "$(sed -n 's/.*is in //p' err)")"
    chmod u+w "home/Documents/My App"; rm -rf tmp/*

    mkdir -p elsewhere; echo linked > elsewhere/r.xls; ln -sf "$PWD/elsewhere/r.xls" "$report"
    cmd /c 'echo through>c:\t.txt & move /y c:\t.txt c:\app\Report.xls' >/dev/null
    is "a link of yours stays a link" "through yes" "$(text < elsewhere/r.xls) $([ -L "$report" ] && echo yes)"

    mkdir -p home/.config; echo 'XDG_DOCUMENTS_DIR="$HOME/Mes documents"' > home/.config/user-dirs.dirs
    cmd /c exit
    is "user-dirs.dirs" yes "$([ -f "home/Mes documents/My App/Report.xls" ] && echo yes)"
    XDG_DOCUMENTS_DIR=$PWD/docs cmd /c exit
    is "XDG_DOCUMENTS_DIR" yes "$([ -f "docs/My App/Report.xls" ] && echo yes)"
  '';

  bits = test "bits" [
    (cmd { pname = "cmd32"; program = "windows/syswow64/cmd.exe"; wine.enable32Bit = true; wine.modules = [ "shell32.dll" ]; })
    (cmd { pname = "both"; wine.enable32Bit = true; wine.modules = [ "shell32.dll" ]; })
    (cmd { })
  ] ''
    is "a 32-bit program" x86 "$(cmd32 /c 'echo %PROCESSOR_ARCHITECTURE%' | text)"
    is "a 64-bit one that starts a 32-bit one" x86 "$(both /c 'c:\windows\syswow64\cmd.exe /c echo %^PROCESSOR_ARCHITECTURE%' | text)"
    is "nothing in 32 bits by default" no "$(cmd /c 'if exist c:\windows\syswow64 (echo yes) else echo no' | text)"
  '';

  dlls = let
    full = (cmd { wine.full = true; }).config.wine.fullPath + "/lib/wine";
    template = module: (cmd module).template;
    overrides = module: "${template module}/prefix/user.reg";
  in test "dlls" [ (cmd { pname = "off"; dlls.shell32 = "disabled"; }) (cmd { }) ] ''
    has() { is "$1" 1 "$(grep -cxF "$2" "$3" || true)"; }
    both=${template { wine.enable32Bit = true; dlls.version = map (a: "${full}/${a}-windows/version.dll") [ "i386" "x86_64" ]; }}/prefix
    is "each file goes where its bits belong" "x86_64 i386" "$(for d in system32 syswow64; do readlink $both/drive_c/windows/$d/version.dll | sed 's,.*wine/,,; s,-windows.*,,'; done | xargs)"
    has "a file is used instead of Wine's" '"version"="native"' $both/user.reg
    has "also when it is loaded by its path" '"*version"="native"' $both/user.reg
    has "native" '"mscoree"="native"' ${overrides { dlls."MSCOREE.dll" = "native"; }}
    has "builtin" '"mscoree"="builtin"' ${overrides { dlls.mscoree = "builtin"; }}
    has "disabled" '"mscoree"=""' ${overrides { dlls.mscoree = "disabled"; }}
    is "a program that needs a disabled DLL" fails "$(off /c echo hi >/dev/null 2>&1 && echo runs || echo fails)"
    is "and without" runs "$(cmd /c echo hi >/dev/null 2>&1 && echo runs || echo fails)"
  '';

  # the warnings are for whoever builds a package; look at what the build prints
  dll-imports = let
    full = (cmd { wine.full = true; }).config.wine.fullPath + "/lib/wine/x86_64-windows";
    spec = module: (cmd module).config.spec;
  in pkgs.runCommandLocal "micro-wine-test-dll-imports" { nativeBuildInputs = [ pkgs.python3Minimal ]; } ''
    build() { python3 -I ${../runtime}/template.py $1 $2 2>&1; }
    build ${spec { dlls.comdlg32 = "${full}/comdlg32.dll"; }} a > log
    grep -F 'dlls.\"comdlg32\" (64 bits) can'"'"'t load without comctl32.dll, which the small Wine leaves out: add to wine.modules' log
    build ${spec { dlls.comdlg32 = pkgs.runCommandLocal "comdlg32.dll" { } "LC_ALL=C sed s/comctl32.dll/nowhere1.dll/g ${lib.escapeShellArg "${full}/comdlg32.dll"} > $out"; }} b > log
    grep -F 'load without nowhere1.dll, which Wine doesn' log
    build ${spec { dlls.comdlg32 = "${full}/comdlg32.dll"; dlls.comctl32 = "${full}/comctl32.dll"; }} c > log
    if grep 'comctl32.dll, which' log; then exit 1; fi
    build ${spec { dlls.shell32 = "${full}/shell32.dll"; }} d > log
    grep -F 'may later load' log | grep gdiplus.dll
    build ${spec { dlls.comdlg32 = pkgs.runCommandLocal "comdlg32.dll" { } "LC_ALL=C sed s/GetClientRect/GetNobodyRect/g ${lib.escapeShellArg "${full}/comdlg32.dll"} > $out"; }} e > log
    grep -F 'needs functions that user32.dll doesn' log | grep GetNobodyRect
    build ${spec { dlls.qcap = "${full}/qcap.dll"; }} f > log
    if grep mentions log; then exit 1; fi
    # the same as a DLL that isn't Wine's
    build ${spec { dlls.qcap = pkgs.runCommandLocal "qcap.dll" { } "LC_ALL=C sed 's/Wine builtin DLL/Some builtin DLL/' ${lib.escapeShellArg "${full}/qcap.dll"} > $out"; }} g > log
    grep -F "mentions COM classes that aren't registered" log | grep -F '(quartz.dll)'
    touch $out
  '';
  dll-core = pkgs.runCommandLocal "micro-wine-test-dll-core" { ok = !(builtins.tryEval (cmd { dlls.KERNEL32 = "native"; }).template.drvPath).success; } ''
    [ -n "$ok" ] && touch $out
  '';
  dll-not = refuses "dll-not" "isn't a Windows DLL" { dlls.x = ./app/Read.txt; };
  dll-bits = refuses "dll-bits" "set wine.enable32Bit" { dlls.version = "${(cmd { wine.enable32Bit = true; }).wine}/lib/wine/i386-windows/version.dll"; };
  dll-twice = refuses "dll-twice" "two files for 64 bits" { dlls.version = let v = "${(cmd { }).wine}/lib/wine/x86_64-windows/version.dll"; in [ v v ]; };

  com = test "com" (let
    script = args: cmd ({ program = "windows/system32/cscript.exe"; files."app" = ./app; } // args);
    all = script { pname = "all"; wine = { modules = [ "cscript.exe" "wscript.exe" ]; com = [ "vbscript.dll" "scrrun.dll" "wshom.ocx" ]; }; };
    some = script { pname = "some"; wine = { modules = [ "cscript.exe" ]; com = [ "vbscript.dll" "scrrun.dll" ]; }; };
  in [ all (pkgs.runCommandLocal "learn" { } "mkdir -p $out/bin; ln -s ${some.learn}/bin/some $out/bin/some-learn; ln -s ${all.learn}/bin/all $out/bin/all-learn") ]) ''
    is "a program that uses COM" "it works" "$(all //nologo 'c:\app\com.vbs' | text)"
    some-learn //nologo 'c:\app\com.vbs' 2> log || true; cat log
    is "what a run asked for in vain" 1 "$(grep -c 'type library in wscript.exe: add to wine.modules' log)"
    is "without Wine's messages" 0 "$(grep -cE '^[0-9a-f]{4}:' log || true)"
    is "a run's output" "it works" "$(all-learn //nologo 'c:\app\com.vbs' 2>/dev/null | text)"
    code=0; all-learn 'c:\app\none.vbs' >/dev/null 2>&1 || code=$?
    is "and its exit code" 1 $code
  '';
  com-none = refuses "com-none" "has nothing to register" { wine.com = [ "version.dll" ]; };

  no-32-bits = refuses "no-32-bits" "set wine.enable32Bit" {
    program = "app/cmd.exe";
    files."app/cmd.exe" = "${(cmd { wine.enable32Bit = true; }).wine}/lib/wine/i386-windows/cmd.exe";
  };
  no-program = refuses "no-program" "isn't on the C: drive" { program = "app/none.exe"; files."app" = ./app; };
  no-source = refuses "no-source" "has no source" { files."app/none.txt".mode = "copy"; };
  bind-copy = refuses "bind-copy" "both `bind` and mode" { files."app" = { source = ./app; mode = "copy"; bind = "$HOME/x"; }; };
  bind-type = refuses "bind-type" "add type" { files."app".bind = "$HOME/x"; };
  in-bind = refuses "in-bind" "is bound" { files."app" = { source = ./app; bind = "$HOME/x"; }; files."app/Read.txt" = ./app/Read.txt; };
  same-value = refuses "same-value" "set twice" { registry.HKCU.a.Name = "x"; registry.HKCU.a.NAME = "y"; };
}
