"""After a run with Wine's messages in a file: shows what the program printed there itself, and lists
the DLLs and COM classes that it asked for in vain.

  learn.py <messages> <name> <Wine's lib/wine> <Wine folder>
"""
import os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pe import classes  # noqa: E402

# Wine's own processes, which every start has
OWN = {"wineboot.exe", "services.exe", "svchost.exe", "plugplay.exe", "winedevice.exe", "explorer.exe", "conhost.exe", "start.exe", "rpcss.exe"}


def main():
    log, name, wine, prefix = sys.argv[1:]
    in_wine = {n.lower() for n in os.listdir(os.path.join(wine, "x86_64-windows"))}
    programs, failed, unregistered, others = {}, {}, {}, {}
    with open(log, encoding="utf-8", errors="replace") as f:
        for line in f:
            message = re.match(r"([0-9a-f]{4,}):[0-9a-f]{4,}:(?:trace|warn|err|fixme):(\w+):(.*)", line)
            if not message:
                sys.stderr.write(line)
                continue
            process, channel, text = message.groups()
            if channel == "loaddll":
                loaded = re.search(r'Loaded L"(?:[^"]*\\)?([^"\\]+\.exe)"', text, re.I)
                if loaded:
                    programs.setdefault(process, loaded[1].lower())
            for pattern in (r'Failed to load module L"([^"]+)"; status=c0000135', r"import_dll Library (\S+) \(which is needed by"):
                found = re.search(pattern, text)
                if found:
                    failed.setdefault(process, {})[re.split(r"[\\/]", found[1])[-1].lower()] = None
            found = re.search(r"class (\{[0-9a-fA-F-]{36}\}) not registered", text)
            if found:
                unregistered.setdefault(process, {})[found[1].upper()] = None

            found = re.search(r"couldn't open key for ProgID L\"([^\"]+)\"", text)
            if found:
                unregistered.setdefault(process, {})[found[1]] = None
            found = re.search(r'Loading of typelib L"([^"]+)" failed', text)
            if found:
                others.setdefault(process, {})[f"type library in {found[1]}: add to wine.modules" if found[1].lower() in in_wine else f"type library {found[1]}"] = None
            found = re.search(r"No PSFactoryBuffer object is registered for IID (\{[^}]+\})", text)
            if found:
                others.setdefault(process, {})[f"interface {found[1]} (how to pass it on between programs)"] = None

    ours = lambda found: dict.fromkeys(x for process, names in found.items() if programs.get(process) not in OWN for x in names)
    windows = os.path.join(prefix, "drive_c", "windows")
    there = {n.lower() for d in ("system32", "syswow64") if os.path.isdir(os.path.join(windows, d)) for n in os.listdir(os.path.join(windows, d))}
    lines = []
    for dll in ours(failed):
        dll = dll if "." in dll else dll + ".dll"
        if dll not in there:
            lines.append(f"{dll}: " + ("add to wine.modules" if dll in in_wine else "Wine doesn't have it; add to dlls or files"))
    known = {}
    for clsid, text, ids, dll in classes(os.path.join(wine, "x86_64-windows")):
        for key in (clsid, *(i.upper() for i in ids)):
            known.setdefault(key, (text, dll))
    for key in ours(unregistered):
        text, dll = known.get(key.upper(), (None, None))
        lines.append(f"COM class {text} ({key}): add {dll} to wine.com" if dll else f"COM class {key}: Wine doesn't have it")
    lines += ours(others)
    print(f"\n{name}: " + ("all DLLs and COM classes that it asked for were there" if not lines else "it asked for these, which aren't there:"), file=sys.stderr)
    for line in lines:
        print("  " + line, file=sys.stderr)


main()
