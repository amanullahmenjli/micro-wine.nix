"""Copies a part of Wine that is complete: with a file goes all that it needs, as wine_needs.py has it.

  wine_minimal.py <parts.json> <needs.json> <Wine's folder> <output folder>
"""
import json, os, shutil, sys


def fail(message):
    sys.exit(f"micro-wine: {message}")


def closed(names, needs, where):
    found, queue = set(), list(names)
    while queue:
        name = queue.pop()
        if name in found:
            continue
        if name not in needs:
            fail(f"this Wine has no {name} ({where})")
        found.add(name)
        queue += needs[name]
    return found


def copy(source, target):
    os.makedirs(os.path.dirname(target), exist_ok=True)
    if os.path.isdir(source):
        shutil.copytree(source, target, symlinks=True)
    else:
        shutil.copy(source, target)


def main():
    parts, needs = (json.load(open(path, encoding="utf-8")) for path in sys.argv[1:3])
    root, out = sys.argv[3:]
    lower = lambda names: [name.lower() for name in names]
    left_out = parts["without"]

    chosen = {"x86_64-windows": lower(parts["modules"] + parts["modules64"])}
    if parts["enable32Bit"]:
        chosen["x86_64-windows"] += lower(parts["wow64"])
        chosen["i386-windows"] = lower(parts["modules"])
    # DLLs whose Unix driver isn't a matching `something.drv` in the Windows folder (e.g. CoreAudio).
    unix_drivers = {"mmdevapi.dll": ["winecoreaudio.so"], "dsound.dll": ["winecoreaudio.so"]}
    # winmm hard-codes wavemapper -> msacm32.drv (see dlls/winmm/lolvldrv.c); winmm.dll alone is not enough.
    winmm_extras = {"winmm.dll": ["msacm32.drv"]}
    stems = set()
    for arch, names in chosen.items():
        folder = os.path.join(root, "lib", "wine", arch)
        real = {name.lower(): name for name in os.listdir(folder)}
        # (a few parts exist for 64 bits only)
        names = [n for n in names if arch == "x86_64-windows" or n in real]
        for mod in list(names):
            names += lower(winmm_extras.get(mod, []))
        for name in closed(names, needs[arch], arch):
            copy(os.path.join(folder, real[name]), os.path.join(out, "lib", "wine", arch, real[name]))
            stems.add(name.rpartition(".")[0])

    extra_unix = {so for names in chosen.values() for mod in names for so in unix_drivers.get(mod, [])}
    # the half of a DLL that is on the Unix side, and what that needs
    unix = ["wine"] + sorted(
        {name for name in needs["unix"] if name.endswith(".so") and name[:-3] in stems} | extra_unix
    )
    libraries = {name: [n for n in needed if n not in left_out] for name, needed in needs["unix"].items()}
    for name in closed(unix + ["wineserver"], libraries, "Unix"):
        if name in unix:
            copy(os.path.join(root, "lib", "wine", "x86_64-unix", name), os.path.join(out, "lib", "wine", "x86_64-unix", name))
        elif name != "wineserver":
            copy(os.path.join(root, "lib", name), os.path.join(out, "lib", name))

    for name in ("wine", "wineserver"):
        copy(os.path.join(root, "bin", name), os.path.join(out, "bin", name))
    for name in parts["nls"]:
        copy(os.path.join(root, "share", "wine", "nls", f"{name}.nls"), os.path.join(out, "share", "wine", "nls", f"{name}.nls"))
    if parts["fonts"]:
        # (the others are pictures of letters in a few sizes, which can't be smooth or grow with the screen)
        for name in os.listdir(os.path.join(root, "share", "wine", "fonts")):
            if name.endswith(".ttf"):
                copy(os.path.join(root, "share", "wine", "fonts", name), os.path.join(out, "share", "wine", "fonts", name))
    copy(os.path.join(root, "share", "wine", "wine.inf"), os.path.join(out, "share", "wine", "wine.inf"))


main()
