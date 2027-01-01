# Each check builds packages around programs that come with Wine (cmd, reg) and runs them.
{ pkgs, microWine }:

let
  inherit (pkgs) lib;
  inherit (microWine) reg;
  cmd = module: microWine.mkApp { imports = [ module ]; pname = lib.mkDefault "cmd"; version = "1"; program = lib.mkDefault "windows/system32/cmd.exe"; wine.modules = [ "cmd.exe" "reg.exe" ]; };

  full = (cmd { wine.full = true; }).config.wine.fullPath;
  wineFile = arch: name: "${full}/lib/wine/${arch}-windows/${name}";
  # one of Wine's files as if it weren't, changed by a sed command
  foreign = arch: name: change: pkgs.runCommandLocal name { } ''
    LC_ALL=C sed 's/Wine builtin DLL/Some foreign DLL/${lib.optionalString (change != "") "; ${change}"}' ${lib.escapeShellArg (wineFile arch name)} > $out
  '';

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

  # a folder with a program in it, as a package has it
  inApp = pkgs.runCommandLocal "in-app" { } "mkdir $out; cp ${lib.escapeShellArg (wineFile "x86_64" "cmd.exe")} $out/cmd.exe; cp ${./app/Read.txt} $out/Read.txt";

  # a package that must not build, with a message that has these words
  refuses = name: words: module: pkgs.runCommandLocal "micro-wine-test-${name}" { failed = pkgs.testers.testBuildFailure (cmd module).template; } ''
    grep -F ${lib.escapeShellArg words} $failed/testBuildFailure.log
    touch $out
  '';
in
{
  process = test "process" [ (cmd { }) (cmd { pname = "own"; program = "app/cmd.exe"; files."app" = inApp; }) (cmd { pname = "yours"; program = "app/cmd.exe"; files."app" = { source = inApp; bind = "$HOME/app"; }; }) pkgs.python3Minimal ] ''
    is "output" hello "$(cmd /c echo hello | text)"
    is "nothing on stderr" "" "$(cmd /c echo hello 2>&1 >/dev/null)"
    is "standard error" oops "$(cmd /c 'echo oops>&2' 2>&1 >/dev/null | text)"
    is "input" "got b" "$(echo b | cmd /c 'set /p A= & call echo got %A%' | text | sed 's/^ //')"
    for pair in 0:0 7:7 255:255 256:1; do
      code=0; cmd /c exit ''${pair%:*} || code=$?
      is "exit code ''${pair%:*}" ''${pair#*:} $code
    done
    is "arguments stay apart" '"a b" c\d' "$(cmd /c echo 'a b' 'c\d' | text)"
    is "it starts in its own folder" 'C:\windows\system32' "$(cmd /c cd | text)"
    is "a folder from the Nix store too" 'C:\app' "$(own /c cd | text)"
    is "so a file opens without its path" "from the package" "$(own /c type Read.txt | text)"
    is "and C:\ when the folder is yours" 'C:\' "$(yours /c cd | text)"
    is "there is no Z: with the rest of the Mac" no "$(cmd /c 'if exist Z:\ (echo yes) else (echo no)' | text)"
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
    prefix = module: "${(cmd module).template}/prefix";
  in test "dlls" [ (cmd { }) ] ''
    has() { is "$1" 1 "$(grep -cxF "$2" "$3" || true)"; }
    both=${prefix { wine.enable32Bit = true; dlls.version = map (arch: wineFile arch "version.dll") [ "i386" "x86_64" ]; }}
    is "each file goes where its bits belong" "x86_64 i386" "$(for d in system32 syswow64; do readlink $both/drive_c/windows/$d/version.dll | sed 's,.*wine/,,; s,-windows.*,,'; done | xargs)"
    has "a file is used instead of Wine's" '"version"="native"' $both/user.reg
    has "also when it is loaded by its path" '"*version"="native"' $both/user.reg
    has "native" '"mscoree"="native"' ${prefix { dlls."MSCOREE.dll" = "native"; files."windows/system32/mscoree.dll" = foreign "x86_64" "version.dll" ""; }}/user.reg
    has "builtin" '"version"="builtin"' ${prefix { dlls.version = "builtin"; }}/user.reg
    has "disabled" '"mscoree"=""' ${prefix { dlls.mscoree = "disabled"; }}/user.reg
  '';

  # Every way in which something that is needed can be missing makes the build fail, and says what.
  needs = let
    program = file: { program = "app/${file}"; files."app/${file}" = foreign "x86_64" file ""; };
    cases = [
      { words = [ "ddraw.dll: add to wine.modules" "needed to start" ]; module.dlls.amstream = foreign "x86_64" "amstream.dll" ""; }
      { words = [ "nowhe.dll: Wine doesn't have it: add to dlls or files" ]; module.dlls.amstream = foreign "x86_64" "amstream.dll" "s/ddraw[.]dll/nowhe.dll/g"; }
      { words = [ "winhttp.dll: add to wine.modules" "loaded when it is first used" ]; module.dlls.hnetcfg = foreign "x86_64" "hnetcfg.dll" ""; }
      { words = [ "dsound.dll: add to wine.modules" "loaded in the code" ]; module.dlls.mcicda = foreign "x86_64" "mcicda.dll" ""; }
      { words = [ "user32.dll!GetNobodyRect: this user32.dll doesn't have it" ]; module.dlls.comdlg32 = foreign "x86_64" "comdlg32.dll" "s/GetClientRect/GetNobodyRect/g"; }
      # one for 32 bits, of which only that half is missing
      { words = [ "ddraw.dll: add to wine.modules" ]; module = { wine.enable32Bit = true; dlls.amstream = foreign "i386" "amstream.dll" ""; }; }
      # switched off, though it is there
      { words = [ "dsound.dll: it is disabled in `dlls`" ]; module = { wine.modules = [ "dsound.dll" ]; dlls = { dsound = "disabled"; mcicda = foreign "x86_64" "mcicda.dll" ""; }; }; }
      # a program with windows, and nothing to draw them
      { words = [ "display: add to features" "has windows: program" "features = [" ]; module = program "view.exe"; }
      # also when it is one that the program can start
      { words = [ "display: add to features" "has windows: view.exe" ]; module = lib.recursiveUpdate (program "whoami.exe") { files."app/view.exe" = foreign "x86_64" "view.exe" ""; }; }
      # a DLL in the program's folder that nothing refers to, as plugins are
      { words = [ "ddraw.dll: add to wine.modules" "needed to start: plugins/filter.dll" ]; module = lib.recursiveUpdate (program "whoami.exe") { files."app/plugins/filter.dll" = foreign "x86_64" "amstream.dll" ""; }; }
      { words = [ "helper.exe: set wine.enable32Bit" ]; module = lib.recursiveUpdate (program "whoami.exe") { files."app/helper.exe" = foreign "i386" "whoami.exe" ""; }; }
      # COM classes
      { words = [ "quartz.dll!COM: add to wine.com" ]; module.dlls.qcap = foreign "x86_64" "qcap.dll" ""; }
      # what `dlls` and `without` say has to be true
      { words = [ "there is no mscoree.dll that isn't Wine's" ]; module.dlls.mscoree = "native"; }
      { words = [ "the small Wine has no mscoree.dll" ]; module.dlls.mscoree = "builtin"; }
      { words = [ "`without` has ddraw.dll, which nothing misses" ]; module.without."ddraw.dll" = "no need"; }
    ];
    log = module: "${pkgs.testers.testBuildFailure (cmd module).template}/testBuildFailure.log";
  in pkgs.runCommandLocal "micro-wine-test-needs" { } ''
    has() { grep -qF -- "$2" $1 || { echo "FAILED: no \"$2\" in:"; cat $1; exit 1; }; echo "ok: $2"; }
    ${lib.concatMapStrings (case: lib.concatMapStrings (words: "has ${log case.module} ${lib.escapeShellArg words}\n") case.words) cases}
    # and with what it asks for, or a reason, it builds
    ls ${(cmd { dlls.mcicda = foreign "x86_64" "mcicda.dll" ""; wine.modules = [ "dsound.dll" ]; }).template}
    ls ${(cmd { dlls.mcicda = foreign "x86_64" "mcicda.dll" ""; without."dsound.dll" = "it plays no sound"; }).template}
    ls ${(cmd (program "whoami.exe")).template} ${(cmd (lib.recursiveUpdate (program "view.exe") { features = [ "display" ]; })).template}
    touch $out
  '';

  # The small Wine is complete: nothing in it needs what isn't there.
  complete = let wine = (cmd { wine.enable32Bit = true; }).wine; in pkgs.runCommandLocal "micro-wine-test-complete" { nativeBuildInputs = [ pkgs.python3Minimal ]; } ''
    python3 -I - ${pkgs.callPackage ../pkgs/wine-needs.nix { wine = wine.full; }} ${wine} <<'EOF'
    import json, os, sys
    needs, wine = json.load(open(sys.argv[1])), sys.argv[2]
    for arch in ("x86_64-windows", "i386-windows"):
        there = {n.lower() for n in os.listdir(f"{wine}/lib/wine/{arch}")}
        missing = {n: m for n in there if (m := [d for d in needs[arch][n] if d not in there])}
        assert not missing, missing
    assert "apisetschema.dll" in there # (what DLLs with names like api-ms-win-core-file-l1-1-0 stand for)
    assert "libgnutls.30.dylib" in os.listdir(f"{wine}/lib")
    EOF
    touch $out
  '';
  # (the programs of a build can't open windows on the Mac's screen)
  display = let
    app = cmd { pname = "reg"; program = "windows/system32/reg.exe"; features = [ "display" ]; wine.enable32Bit = true; };
  in test "display" [ app ] ''
    value() { reg query "$1" /v "$2" | text | sed -n "s/^ *$2 *REG_[A-Z]* *//p"; }
    prefix=${app.template}/prefix; wine=${app.config.wine.path}
    is "the driver" 2 "$(ls $wine/lib/wine/*/winemac.drv | wc -l | xargs)"
    is "fonts" yes "$([ -e $wine/share/wine/fonts/marlett.ttf ] && echo yes)"
    is "Segoe UI" segoeui.ttf "$(value 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' 'Segoe UI (TrueType)')"
    test -f "$prefix/drive_c/windows/Fonts/segoeui.ttf"
    is "newer window controls, in 64 and 32 bits" "x86_64 i386" "$(for a in amd64 x86; do readlink $prefix/drive_c/windows/winsxs/''${a}_microsoft.windows.common-controls_*/comctl32.dll | sed -n 's,.*wine/\(.*\)-windows/comctl32_v6.dll,\1,p'; done | xargs)"
    is "their manifests" 2 "$(grep -l 'processorArchitecture="\(amd64\|x86\)"' $prefix/drive_c/windows/winsxs/manifests/*common-controls* | wc -l | xargs)"
    is "smooth text" 2 "$(value 'HKCU\Control Panel\Desktop' FontSmoothing)"
    # by the screens that the Mac has
    for scale in 2:0xc0 1:0x60; do
      sed "s,/usr/bin/osascript .*Factor))',echo ''${scale%:*}," ${app}/bin/reg > reg; chmod +x reg; grep -q "echo ''${scale%:*}" reg
      PATH=$PWD:$PATH; hash -r
      is "dots per inch at ''${scale%:*}00 %" ''${scale#*:} "$(value 'HKCU\Control Panel\Desktop' LogPixels)"
    done
  '';
  # every picture that the theme's text names is there, for the controls that programs have
  theme = pkgs.runCommandLocal "micro-wine-test-theme" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    cat > test.py <<'EOF'
    import re, sys
    sys.path.insert(0, sys.argv[1])
    from pe import Module
    theme = Module(sys.argv[2])
    assert next(theme.resources("PACKTHEM_VERSION")) == b"\3\0"
    text = next(theme.resources("TEXTFILE", "THEME_INI")).decode("utf-16-le")
    pictures = {name for name, _ in theme.numbered_resources(2)}
    named = {name.replace(".", "_").upper() for name in re.findall(r"IMAGEFILE\d? = (\S+)", text)}
    assert named == pictures, named ^ pictures
    parts = {part.lower() for part in re.findall(r"^\[(.*?)[\](]", text, re.M)}
    wanted = {"button.pushbutton", "button.checkbox", "button.radiobutton", "button.groupbox", "edit.edittext", "combobox.dropdownbutton",
              "scrollbar.arrowbtn", "scrollbar.thumbbtnvert", "tab.tabitem", "header.headeritem", "progress.fill", "trackbar.thumbbottom",
              "explorer::listview.listitem", "treeview.glyph", "spin.up", "toolbar.button", "tooltip.standard", "status.gripper"}
    assert wanted <= parts, wanted - parts
    EOF
    python3 -I test.py ${../runtime} ${pkgs.callPackage ../pkgs/windows-10-theme.nix { wine = pkgs.callPackage ../pkgs/wine.nix { }; }}
    touch $out
  '';
  font-set = pkgs.runCommandLocal "micro-wine-test-font-set" {
    ok = !(builtins.tryEval (cmd {
      features = [ "display" ];
      display.fonts.sets = [ "nope" ];
    }).template.drvPath).success;
  } ''
    [ -n "$ok" ] && touch $out
  '';
  font-include = let
    app = cmd {
      features = [ "display" ];
      display.fonts.include = [ "segoeui.ttf" "tahoma.ttf" ];
    };
  in test "font-include" [ app ] ''
    prefix=${app.template}/prefix
    count=$(ls "$prefix/drive_c/windows/Fonts" | wc -l | tr -d ' ')
    is "only the chosen files" 2 "$count"
    test -f "$prefix/drive_c/windows/Fonts/segoeui.ttf"
    test ! -f "$prefix/drive_c/windows/Fonts/arial.ttf"
  '';

  no-feature = pkgs.runCommandLocal "micro-wine-test-no-feature" { ok = !(builtins.tryEval (cmd { features = [ "none" ]; }).template.drvPath).success; } ''
    [ -n "$ok" ] && touch $out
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
  in [ all ]) ''
    is "a program that uses COM" "it works" "$(all //nologo 'c:\app\com.vbs' | text)"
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
