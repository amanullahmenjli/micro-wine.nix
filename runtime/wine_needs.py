"""Lists what each file of a Wine needs of the others, so that a part of Wine can be complete.

  wine_needs.py <Wine's folder>    writes JSON: by processor and file, the files that it starts with,
                                   loads later, loads in its code or passes functions on to; and for
                                   the Unix side, the libraries of each .so
"""
import json, os, re, sys
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pe import Module, api_sets, host_of  # noqa: E402


def windows(folder):
    sets = api_sets(os.path.join(folder, "apisetschema.dll"))
    files = {name.lower(): os.path.join(folder, name) for name in sorted(os.listdir(folder))}

    def needs(name):
        module = Module(files[name])
        if not module.valid:
            return name, []
        found = [*module.imports(), *module.later_imports(), *module.loads(files[name])[0], *module.forwards()]
        hosts = {host_of(n, sets) for n in found} - {None, name}
        unknown = sorted(n for n in hosts if n not in files)
        if unknown:
            print(f"{name} names {', '.join(unknown)}, which this Wine doesn't have", file=sys.stderr)
        return name, sorted(n for n in hosts if n in files)

    with ThreadPoolExecutor(os.cpu_count()) as pool:
        return dict(pool.map(needs, files))


def unix(folder, libraries):
    """By the names in the files: a .so opens some of its libraries only when it uses them."""
    there = set(os.listdir(libraries))
    found = {}

    def add(name, path):
        with open(path, "rb") as f:
            names = {n.decode("ascii") for n in re.findall(rb"lib[A-Za-z0-9_.+-]+?\.dylib|[A-Za-z]+\.framework(?=/)", f.read())}
        # (most libraries also have a second name, which is a link)
        found[name] = sorted(n for n in names & there if os.path.realpath(os.path.join(libraries, n)) != os.path.realpath(path))
        for library in found[name]:
            if library not in found and library.endswith(".dylib"):
                add(library, os.path.join(libraries, library))

    for name in sorted(os.listdir(folder)):
        add(name, os.path.join(folder, name))
    for name in ("wineserver",):
        add(name, os.path.join(os.path.dirname(libraries), "bin", name))
    return found


root = sys.argv[1]
json.dump({
    **{arch: windows(os.path.join(root, "lib", "wine", arch)) for arch in ("x86_64-windows", "i386-windows")},
    "unix": unix(os.path.join(root, "lib", "wine", "x86_64-unix"), os.path.join(root, "lib")),
}, sys.stdout, indent=1, sort_keys=True)
