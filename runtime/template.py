"""Builds what each run's Wine folder starts from: drive_c with links into the Nix store and the
files to copy, the registry, and the list of files to bind.

  template.py <spec.json> <output folder>
"""
import json, os, re, shutil, sys, uuid

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pe import Module, api_sets, classes, host_of, registrations, rgs_entries  # noqa: E402

HOST_USER = "@host-user@"  # the launcher puts the real name in its place


def fail(message):
    sys.exit(f"micro-wine: {message}")


# --- files


class Drive:
    def __init__(self, root, user):
        self.root, self.user, self.binds = root, user, {}
        os.makedirs(root)

    def parts(self, path):
        names = [n for n in re.split(r"[/\\]+", path) if n]
        if names and names[0].lower() == "c:":
            names = names[1:]
        profile = ["users", self.user]
        known = {"%userprofile%": profile, "%appdata%": profile + ["AppData", "Roaming"], "%localappdata%": profile + ["AppData", "Local"]}
        if names and names[0].startswith("%"):
            if names[0].lower() not in known:
                fail(f"files.\"{path}\": {names[0]} isn't one of %USERPROFILE%, %APPDATA% and %LOCALAPPDATA%")
            names = known[names[0].lower()] + names[1:]
        if not names or any(n in (".", "..") for n in names):
            fail(f"files.\"{path}\" isn't a path on the C: drive")
        return names

    @staticmethod
    def entry(folder, name):
        """The path of `name` in a folder, as Windows finds it: whatever its case."""
        if not os.path.lexists(os.path.join(folder, name)) and os.path.isdir(folder):
            for other in os.listdir(folder):
                if other.lower() == name.lower():
                    return os.path.join(folder, other)
        return os.path.join(folder, name)

    def find(self, names):
        path = self.root
        for name in names:
            path = self.entry(path, name)
        return path

    def open(self, names):
        """A real folder at that path; one that was a link becomes a folder of links."""
        path = self.root
        for name in names:
            path = self.entry(path, name)
            if os.path.islink(path):
                target = os.path.realpath(path)
                if not os.path.isdir(target):
                    fail(f"{name} is a file, so there can't be anything in it")
                os.remove(path)
                os.mkdir(path)
                for child in os.listdir(target):
                    os.symlink(os.path.join(target, child), os.path.join(path, child))
            elif not os.path.lexists(path):
                os.mkdir(path)
            elif not os.path.isdir(path):
                fail(f"{name} is a file, so there can't be anything in it")
        return path

    def place(self, path, source=None, mode="link", bind=None, type=None):
        names = self.parts(path)
        where = f"files.\"{path}\""
        for i in range(1, len(names)):
            if tuple(n.lower() for n in names[:i]) in self.binds:
                fail(f"{where} is in a folder that is bound, so it would end up in your own files")
        target = self.entry(self.open(names[:-1]), names[-1])
        there = os.path.lexists(target)
        if source is None and there:
            source = os.path.realpath(target)
        if source is None and bind is None:
            fail(f"{where} has no source, and no folder above it has that file")
        if source is not None and not os.path.exists(source):
            fail(f"{where}: {source} doesn't exist")
        if bind is not None and mode == "copy":
            fail(f"{where} has both `bind` and mode \"copy\"")

        if bind is None and mode == "link" and there and source == os.path.realpath(target):
            return
        held = None
        if there and not os.path.islink(target) and source == os.path.realpath(target):
            # what is there is a copy of its own: keep it while the path is made anew
            held = target + ".micro-wine"
            os.rename(target, held)
            source = held
        elif there:
            shutil.rmtree(target) if os.path.isdir(target) and not os.path.islink(target) else os.remove(target)

        if bind is not None:
            if source is not None:
                kind = "folder" if os.path.isdir(source) else "file"
                if type not in (None, kind):
                    fail(f"{where} has type \"{type}\", but the package has a {kind} there")
            elif type is None:
                fail(f"{where} binds something that the package doesn't have: add type = \"file\" or type = \"folder\"")
            else:
                kind = type
            seed = ""
            if source is not None:
                seed = os.path.join(os.path.dirname(self.root), "seeds", str(len(self.binds)))
                os.makedirs(os.path.dirname(seed), exist_ok=True)
                copy(source, seed)
            relative = os.path.relpath(target, self.root)
            self.binds[tuple(n.lower() for n in names)] = (kind, relative, bind, seed)
        elif mode == "copy":
            copy(source, target)
        else:
            os.symlink(source, target)
        if held:
            shutil.rmtree(held) if os.path.isdir(held) else os.remove(held)


def copy(source, target):
    if os.path.isdir(source):
        shutil.copytree(source, target)
        for folder, _, files in os.walk(target):
            os.chmod(folder, 0o755)
            for name in files:
                path = os.path.join(folder, name)
                os.chmod(path, os.stat(path).st_mode | 0o600)
    else:
        shutil.copyfile(source, target)
        shutil.copymode(source, target)
        os.chmod(target, os.stat(target).st_mode | 0o600)


# --- registry


class Key:
    """A registry folder. Names keep their case but are compared without it."""

    def __init__(self):
        self.keys, self.values, self.link = {}, {}, None

    def folder(self, name):
        return self.keys.setdefault(name.lower(), (name, Key()))[1]

    def find(self, *names):
        key = self
        for name in names:
            key = key.keys.get(name.lower(), (None, None))[1]
            if key is None:
                return None
        return key

    def fill(self, tree):
        """Adds entries that aren't there yet."""
        for name, item in tree.items():
            if isinstance(item, dict) and "_type" not in item:
                self.folder(name).fill(item)
            else:
                self.values.setdefault(name.lower(), (name, value_text(item, name)))

    def add(self, tree, where):
        for name, item in tree.items():
            here = f"{where}.\"{name}\""
            if "\\" in name and not is_value(item):
                fail(f"{here}: a folder's name can't have a \\ in it; write one level per folder")
            if item is None:
                continue
            if isinstance(item, dict) and item.get("_type") == "micro-wine-reg":
                kind, value = item["kind"], item["value"]
                if kind == "link":
                    self.folder(name).link = value
                elif kind == "both":
                    self.value(name, value["value"], here)
                    self.folder(name).add(value["folder"], here)
                else:
                    self.value(name, item, here)
            elif isinstance(item, dict):
                self.folder(name).add(item, here)
            else:
                self.value(name, item, here)

    def value(self, name, item, where):
        text = value_text(item, where)
        old = self.values.setdefault(name.lower(), (name, text))
        if old[1] != text:
            fail(f"{where} is set twice, to different values (names that differ only in case are the same to Windows)")

    def write(self, out, path=()):
        if path and (self.values or self.link or not self.keys):
            out.append("[" + "\\\\".join(escape(n, "]") for n in path) + "] 0")
            if self.link:
                out += ["#link", '"SymbolicLinkValue"=' + hexadecimal(6, native(self.link).encode("utf-16-le"))]
            for name, text in self.values.values():
                out.append(("@" if name == "@" else '"' + escape(name, '"') + '"') + "=" + text)
            out.append("")
        for name, key in self.keys.values():
            key.write(out, path + (name,))


def is_value(item):
    return not isinstance(item, dict) or item.get("_type") == "micro-wine-reg" and item["kind"] not in ("link", "both")


def native(path):
    root, _, rest = path.partition("\\")
    if root != "HKLM" or not rest:
        fail(f"reg.link \"{path}\": only folders in HKLM can be linked to")
    return "\\Registry\\Machine\\" + rest


def escape(text, end):
    units = text.encode("utf-16-le")
    out = ""
    for i in range(0, len(units), 2):
        code = units[i] | units[i + 1] << 8
        char = chr(code)
        out += "\\" + char if char in ("\\", end) else char if 32 <= code < 127 else f"\\x{code:04x}"
    return out


def hexadecimal(kind, data):
    return ("hex:" if kind == 3 else f"hex({kind:x}):") + ",".join(f"{b:02x}" for b in data)


def value_text(item, where):
    if isinstance(item, str):
        return '"' + escape(item, '"') + '"'
    if isinstance(item, int) and not isinstance(item, bool):
        return f"dword:{item:08x}"
    if isinstance(item, list):
        return 'str(7):"' + "".join(escape(text, '"') + "\\x0000" for text in item) + '"'
    if isinstance(item, dict):
        kind, value = item.get("kind"), item.get("value")
        if kind == "expand" and isinstance(value, str):
            return 'str(2):"' + escape(value, '"') + '"'
        if kind == "binary" and isinstance(value, str) and re.fullmatch(r"([0-9a-fA-F]{2}[ ,]?)*", value):
            return hexadecimal(3, bytes.fromhex(value.replace(",", " ")))
        if kind == "qword" and isinstance(value, int):
            return hexadecimal(11, (value & (1 << 64) - 1).to_bytes(8, "little"))
    fail(f"{where}: {json.dumps(item)} isn't a registry value")


def registry(spec):
    machine, user = Key(), Key()
    machine.add(spec["HKLM"], "registry.HKLM")
    machine.folder("Software").folder("Classes").add(spec["HKCR"], "registry.HKCR")
    user.add(spec["HKCU"], "registry.HKCU")
    return machine, user


def register(machine, user, drive, names):
    """Registers the COM classes of Wine's DLLs, as they do it themselves when Windows is set up."""
    for name in names:
        texts = 0
        for arch, (folder, _) in ARCHES.items():
            path = drive.find(["windows", folder, name])
            if not os.path.isfile(path):
                continue
            for text in registrations(Module(path)):
                texts += 1
                # (32-bit programs are shown syswow64 as system32)
                entries = rgs_entries(text, f"C:\\windows\\system32\\{name}")
                classes, local = entries.pop("HKCR", {}), entries.get("HKLM", {})
                if arch == "i386":
                    # 32-bit programs see these in a place of their own
                    apart = {name: item for name, item in classes.items() if name.lower() in ("clsid", "interface")}
                    classes = {name: item for name, item in classes.items() if name not in apart} | {"Wow6432Node": apart}
                    local = {name: {"Wow6432Node": item} if name.lower() == "software" else item for name, item in local.items()}
                machine.folder("Software").folder("Classes").fill(classes)
                machine.fill(local)
                user.fill(entries.get("HKCU", {}))
        if not texts:
            fail(f"wine.com: {name} has nothing to register")


def write_registry(machine, user, out):
    for file, key, relative in (("system.reg", machine, "Machine"), ("user.reg", user, "User\\\\S-1-5-21-0-0-0-1000")):
        lines = ["WINE REGISTRY Version 2", f";; All keys relative to REGISTRY\\\\{relative}", "", "#arch=win64", ""]
        key.write(lines)
        with open(os.path.join(out, file), "w", encoding="ascii") as f:
            f.write("\n".join(lines) + "\n")


# --- programs and DLLs


ARCHES = {"x86_64": ("system32", 64), "i386": ("syswow64", 32)}


def place_dlls(drive, dlls, enable32Bit):
    """Puts each DLL in the system folder of its kind."""
    placed = {}
    for name, files in dlls.items():
        file = name.lower() if "." in name else name.lower() + ".dll"
        seen = {}
        for path in files:
            module = Module(path) if os.path.isfile(path) else None
            if module is None or not module.valid or not module.is_dll:
                fail(f"dlls.\"{name}\": {path} isn't a Windows DLL")
            if module.machine not in ARCHES:
                fail(f"dlls.\"{name}\": {path} is for another kind of processor")
            folder, bits = ARCHES[module.machine]
            if module.machine in seen:
                fail(f"dlls.\"{name}\" has two files for {bits} bits: {seen[module.machine]} and {path}")
            if bits == 32 and not enable32Bit:
                fail(f"dlls.\"{name}\": {path} is for 32-bit programs: set wine.enable32Bit = true, or leave it out")
            seen[module.machine] = path
            drive.place(f"windows/{folder}/{file}", source=path)
            placed[f'dlls."{name}" ({bits} bits)'] = (path, module)
    return placed


def place_assemblies(drive):
    """Wine's DLLs that programs can ask for in a version of their own, by a manifest, such as the
    window controls in the style of Windows XP and later. Windows keeps those in winsxs."""
    for arch, (folder, _) in ARCHES.items():
        system = drive.find(["windows", folder])
        for name in sorted(os.listdir(system)) if os.path.isdir(system) else []:
            module = Module(os.path.join(system, name)) if name.lower().endswith(".dll") else None
            if module is None or not module.valid or not module.is_wines:
                continue
            for manifest in module.resources(24, "WINE_MANIFEST"):
                processor = {"x86_64": "amd64", "i386": "x86"}[arch]
                text = manifest.decode("utf-8").replace('processorArchitecture=""', f'processorArchitecture="{processor}"')
                identity = dict(re.findall(r'(\w+)="([^"]*)"', re.search(r"<assemblyIdentity[^>]*>", text)[0]))
                full = f"{processor}_{identity['name']}_{identity['publicKeyToken']}_{identity['version']}_none_deadbeef".lower()
                manifests = drive.open(["windows", "winsxs", "manifests"])
                if os.path.lexists(drive.entry(manifests, f"{full}.manifest")):
                    continue  # the package has its own
                files = re.findall(r'<file name="([^"]+)"', text)
                for file in files:
                    source = os.path.join(system, name if len(files) == 1 else file)
                    if os.path.exists(source):
                        drive.place(f"windows/winsxs/{full}/{file}", source=os.path.realpath(source))
                with open(os.path.join(manifests, f"{full}.manifest"), "w", encoding="utf-8") as f:
                    f.write(text)


class Missing:
    """What programs need and don't have, by a name under which the package can say that it does
    without."""

    def __init__(self, without):
        self.without, self.found, self.used = {name.lower(): reason for name, reason in without.items()}, {}, set()

    def add(self, name, who, why, how):
        if name.lower() in self.without:
            self.used.add(name.lower())
        else:
            self.found.setdefault((name, how), {}).setdefault(why, []).append(who)

    def report(self):
        unused = sorted(self.without.keys() - self.used)
        if unused:
            fail(f"`without` has {', '.join(unused)}, which nothing misses: remove it")
        if not self.found:
            return
        lines, options = [], {}
        for (name, how), reasons in self.found.items():
            lines.append(f"  {name}: {how}")
            for why, who in reasons.items():
                lines.append(f"      {why}: {', '.join(who[:3])}{f' and {len(who) - 3} more' if len(who) > 3 else ''}")
            option = re.search(r"(wine\.modules|wine\.com|features)$", how)
            if option:
                options.setdefault(option[1], []).append(name.removesuffix("!COM"))
        lines = ["what the program needs isn't all there:", *lines]
        if options:
            lines += ["To add what there is:"] + [f"  {option} = [ {' '.join(json.dumps(n) for n in names)} ];" for option, names in options.items()]
        lines.append('What the program can do without goes in: without."name" = "the reason";')
        # (as a message, since Nix cuts what a failed build printed)
        tell("\n".join(lines))
        fail(f"{len(self.found)} things that the program needs aren't there: see the list above, or `nix log`")


def check_needs(drive, modules, folder, spec, hive):
    """Fails if something that the files on the drive need isn't there: the program, what is in its
    folder, and all else that isn't Wine's. `modules` has those that have a name of their own."""
    wine = spec["wine"]
    missing = Missing(spec["without"])
    disabled = {name.lower() if "." in name else name.lower() + ".dll" for name in spec["disabled"]}
    checked = dict(modules)
    own = {os.path.realpath(path) for path, _ in modules.values()}
    in_folder = lambda at: {name.lower(): os.path.join(at, name) for name in os.listdir(at)} if at and os.path.isdir(at) else {}
    beside, anywhere = in_folder(folder), set()
    bits = next((m for what, (_, m) in modules.items() if what == "program"), None)
    for at, _, names in os.walk(drive.root, followlinks=True):
        for name in names:
            path = os.path.join(at, name)
            if os.path.realpath(path) in own:
                continue
            module = Module(path)
            if module.valid and not module.is_wines:
                anywhere.add(name.lower())
            # a DLL for the other kind of program can't be meant for this one
            if module.valid and not module.is_wines and (not module.is_dll or bits is None or processor(module) == processor(bits) or is_net(module)):
                checked[os.path.relpath(path, folder or drive.root) if path.startswith(f"{folder}{os.sep}") else os.path.relpath(path, drive.root)] = (path, module)

    in_wine = lambda name, arch: os.path.exists(os.path.join(wine, f"{arch}-windows", name))
    sets = api_sets(os.path.join(wine, "x86_64-windows", "apisetschema.dll"))
    exports, com, untold = {}, {}, []
    winsxs = {name.lower(): os.path.join(at, name) for at, _, names in os.walk(drive.find(["windows", "winsxs"]), followlinks=True) for name in names}
    for what, (path, module) in checked.items():
        arch = processor(module)
        if arch not in ARCHES:
            continue
        if arch == "i386" and not spec["enable32Bit"]:
            missing.add(os.path.basename(path), what, "a 32-bit program", "set wine.enable32Bit = true")
            continue
        system = drive.find(["windows", ARCHES[arch][0]])
        there = {name.lower(): os.path.join(system, name) for name in os.listdir(system)}
        there = {name: at for name, at in {**winsxs, **there, **beside, **in_folder(os.path.dirname(path))}.items() if name not in disabled}

        def need(names, why, by_path=False):
            for name in dict.fromkeys(names):
                host = host_of(name, sets)
                # (code can load a DLL from any folder)
                if by_path and host in anywhere and host not in disabled:
                    continue
                if host is None:
                    missing.add(name, what, why, "Wine doesn't know this name")
                elif host not in there:
                    how = "it is disabled in `dlls`" if host in disabled else "add to wine.modules" if in_wine(host, arch) else "Wine doesn't have it: add to dlls or files"
                    missing.add(host, what, why, how)

        imports, later, native = module.imports(), module.later_imports(), module.net()[1]
        if "mscoree.dll" in imports and "mscoree.dll" not in there:
            missing.add(".NET", what, "a .NET program", "add .NET Framework to files")
        imports.pop("mscoree.dll", None) if is_net(module) else None
        need(imports, "needed to start")
        need(later, "loaded when it is first used")
        need(native, "its functions are called")
        if module.is_program_with_windows() and not spec["display"]:
            missing.add("display", what, "has windows", "add to features")
        if module.is_wines:
            continue  # what these need is there with them

        loaded, unknown = module.loads(path)
        need(loaded, "loaded in the code", by_path=True)
        # .NET and Visual Basic 6 load DLLs in ways of their own
        own_way = "DllFunctionCall" in imports.get("msvbvm60.dll", []) or any(f.startswith("LoadLibrary") for f in native.get("kernel32.dll", []))
        if unknown or own_way:
            known = {*imports, *later, *native, *loaded, "mscoree.dll"}
            named = [n for n in sorted(module.mentions()) if n not in known and n not in there and n not in anywhere and in_wine(n, arch)]
            for name in named:
                missing.add(name, what, "named in the file, which loads DLLs by names that aren't fixed", "add to wine.modules")
            if unknown and not named:
                untold.append(what)

        for name, functions in [*imports.items(), *native.items()]:
            host = host_of(name, sets)
            if not host or not there.get(host) or not functions:
                continue
            file = os.path.realpath(there[host])
            if file not in exports:
                exports[file] = Module(file).exports()
            # (.NET finds DrawText as DrawTextA or DrawTextW, and #5 by its number)
            names = lambda f: [f] if name not in native else [int(f[1:])] if re.fullmatch(r"#\d+", f) else [f, f"{f}A", f"{f}W"]
            for function in dict.fromkeys(functions):
                if not any(n in exports[file] for n in names(function)):
                    missing.add(f"{host}!{function}", what, "called", f"this {host} doesn't have it")

        # COM classes, by their number or name in the file
        if arch not in com:
            known = list(classes(os.path.join(wine, f"{arch}-windows")))
            com[arch] = {uuid.UUID(c).bytes_le: (c, n, d) for c, n, _, d in known}, {i.lower(): (c, n, d) for c, n, ids, d in known for i in ids}
        by_number, by_name = com[arch]
        used = {by_number[g] for g in module.guids() & by_number.keys()} | {by_name[w] for w in module.words() & by_name.keys()}
        root = ["Software", "Classes"] + (["Wow6432Node"] if arch == "i386" else []) + ["CLSID"]
        unregistered = {}
        for clsid, name, dll in sorted(used):
            if not hive.find(*root, clsid):
                unregistered.setdefault(dll, []).append(name)
        for dll, names in unregistered.items():
            missing.add(f"{dll}!COM", what, f"in the file: {', '.join(names[:3])}{', ...' if len(names) > 3 else ''}", f"add to wine.com")

    if untold:
        warn("these also load DLLs by names that can't be told from their code. All names of Windows' DLLs in them are there, but "
             f"others wouldn't be noticed: {', '.join(untold)}")
    missing.report()


def processor(module):
    # (a .NET program can have the 32-bit form and run in 64 bits)
    return "x86_64" if module.machine == "i386" and not module.needs_32_bits() else module.machine


def is_net(module):
    return module.valid and module.directory(14) is not None


def check_dlls(drive, spec):
    """Fails if `dlls` chooses a version of a DLL that isn't there."""
    for name, order in spec["orders"].items():
        file = name.lower() if "." in name else name.lower() + ".dll"
        paths = [drive.find(["windows", folder, file]) for folder, _ in ARCHES.values()]
        paths += [os.path.join(at, n) for at, _, names in os.walk(drive.find(["windows", "winsxs"]), followlinks=True) for n in names if n.lower() == file]
        found = [Module(p).is_wines for p in paths if os.path.isfile(p)]
        if order == "native" and False not in found:
            fail(f"dlls.\"{name}\" is \"native\", but there is no {file} that isn't Wine's: add it to files, or give it here")
        if order == "builtin" and True not in found:
            fail(f"dlls.\"{name}\" is \"builtin\", but the small Wine has no {file}: add it to wine.modules")


def start_folder(drive, program, bound):
    """The folder that the program starts in, relative to C:, as Windows does it: its own, so that it
    finds the files that it opens without a path. It is a real folder of the Wine folder (Wine only
    knows a current folder that is on a drive), unless it is one of yours: then C:\\."""
    if bound:
        return ""
    folder = os.path.dirname(program)
    names = drive.parts(os.path.relpath(folder, drive.root)) if folder != drive.root else []
    drive.open(names)
    return "/".join(names)


def tell(message):
    # (a form that Nix shows even when it doesn't show what a build prints)
    print("@nix " + json.dumps({"action": "msg", "level": 0, "msg": f"micro-wine: {message}"}), file=sys.stderr)


def warn(message):
    tell(f"warning: {message}")


# ---


def main():
    with open(sys.argv[1], encoding="utf-8") as f:
        spec = json.load(f)
    out = sys.argv[2]
    os.makedirs(out)
    prefix = os.path.join(out, "prefix")
    os.mkdir(prefix)
    drive = Drive(os.path.join(prefix, "drive_c"), spec["user"] or HOST_USER)

    # folders above first, so that a more specific path finds them in place
    for path, file in sorted(spec["files"].items(), key=lambda f: (len(drive.parts(f[0])), f[0])):
        drive.place(path, **file)
    modules = place_dlls(drive, spec["dlls"], spec["enable32Bit"])
    place_assemblies(drive)
    for path in ("windows/temp", "%APPDATA%", "%LOCALAPPDATA%"):
        names = drive.parts(path)
        if not any(tuple(n.lower() for n in names[:i]) in drive.binds for i in range(1, len(names) + 1)):
            drive.open(names)

    names = drive.parts(spec["program"])
    bound = any(tuple(n.lower() for n in names[:i]) in drive.binds for i in range(1, len(names) + 1))
    program = drive.find(names)
    if not bound and not os.path.isfile(program):
        fail(f"program \"{spec['program']}\" isn't on the C: drive: is it in `files`?")
    if not bound and not spec["enable32Bit"] and Module(program).needs_32_bits():
        fail(f"program \"{spec['program']}\" is a 32-bit program: set wine.enable32Bit = true")
    folder = start_folder(drive, program, bound)
    machine, user = registry(spec["registry"])
    register(machine, user, drive, spec["com"])
    write_registry(machine, user, prefix)
    check_dlls(drive, spec)
    if bound:
        warn("the program is one of your own files (`bind`), so the build can't check what it needs")
    elif Module(program).valid:
        modules = {"program": (program, Module(program)), **modules}
    # (the folder of a program that comes with Windows isn't its own)
    own = not bound and not os.path.relpath(program, drive.root).lower().startswith("windows" + os.sep)
    check_needs(drive, modules, os.path.dirname(program) if own else None, spec, machine)
    dos = os.path.join(prefix, "dosdevices")
    os.mkdir(dos)
    # C: only: no Z:, so the program doesn't see the rest of the Mac
    os.symlink("../drive_c", os.path.join(dos, "c:"))
    with open(os.path.join(prefix, ".update-timestamp"), "w") as f:
        f.write("disable\n")  # keep Wine from filling the folder with its defaults
    with open(os.path.join(out, "program"), "w") as f:
        f.write("C:\\" + os.path.relpath(program, drive.root).replace("/", "\\"))
    with open(os.path.join(out, "folder"), "w") as f:
        f.write(folder)
    with open(os.path.join(out, "binds"), "w") as f:
        for fields in drive.binds.values():
            f.write("\t".join(field or "-" for field in fields) + "\n")


main()
