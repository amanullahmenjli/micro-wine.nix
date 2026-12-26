# What Wine needs to start a program that has no windows, found by watching what it loads and
# removing what isn't missed.
{
  modules = [
    # the core of Windows
    "ntdll.dll" "kernel32.dll" "kernelbase.dll" "advapi32.dll" "sechost.dll" "rpcrt4.dll" "ucrtbase.dll" "msvcrt.dll" "msvcp_win.dll"
    "user32.dll" "win32u.dll" "gdi32.dll" "imm32.dll" "version.dll" "shlwapi.dll" "shcore.dll" "userenv.dll" "psapi.dll" "mpr.dll" "apphelp.dll"
    "ole32.dll" "oleaut32.dll" "combase.dll" "coml2.dll" "setupapi.dll" "cfgmgr32.dll" "winspool.drv"
    # cryptography and network
    "bcrypt.dll" "bcryptprimitives.dll" "cryptbase.dll" "crypt32.dll" "ncrypt.dll" "rsaenh.dll" "ws2_32.dll" "dnsapi.dll" "iphlpapi.dll" "nsi.dll" "wininet.dll"
    # small programs: a shell, and what scripts expect
    "cmd.exe" "reg.exe" "start.exe" "rundll32.exe"
  ];
  modules64 = [
    # runs 32-bit programs in a 64-bit Wine
    "wow64.dll" "wow64cpu.dll" "wow64win.dll"
    # Wine's own start-up and services
    "wineboot.exe" "services.exe" "svchost.exe" "plugplay.exe" "winedevice.exe" "explorer.exe" "conhost.exe" "wevtsvc.dll" "shell32.dll"
    "ntoskrnl.exe" "mountmgr.sys" "nsiproxy.sys" "ndis.sys" "winebus.sys" "winehid.sys" "hidclass.sys" "hidparse.sys"
  ];
  unixLibs = [ "ntdll" "win32u" "crypt32" "ws2_32" "dnsapi" "nsiproxy" "mountmgr" "winebus" "localspl" "secur32" ];
  # FreeType is loaded at every start; without it Wine prints a warning each time.
  dylibs = [
    "libinotify.0.dylib" "libfreetype.6.dylib" "libpng16.16.dylib" "libz.1.dylib" "libbz2.1.0.dylib" "libbrotlidec.1.dylib" "libbrotlicommon.1.dylib"
  ];
  nls = [
    "locale" "sortdefault" "l_intl" "normidna" "normnfc" "normnfd" "normnfkc" "normnfkd"
    "c_437" "c_850" "c_1250" "c_1252" "c_10000" "c_20127" "c_28591"
  ];
}
