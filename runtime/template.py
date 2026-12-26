"""Builds what each run's Wine folder starts from: drive_c with links into the Nix store and the
files to copy, the registry, and the list of files to bind.

  template.py <spec.json> <output folder>
"""
import json, os, re, shutil, sys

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


def registry(spec, out):
    machine, user = Key(), Key()
    machine.add(spec["HKLM"], "registry.HKLM")
    machine.folder("Software").folder("Classes").add(spec["HKCR"], "registry.HKCR")
    user.add(spec["HKCU"], "registry.HKCU")
    for file, key, relative in (("system.reg", machine, "Machine"), ("user.reg", user, "User\\\\S-1-5-21-0-0-0-1000")):
        lines = ["WINE REGISTRY Version 2", f";; All keys relative to REGISTRY\\\\{relative}", "", "#arch=win64", ""]
        key.write(lines)
        with open(os.path.join(out, file), "w", encoding="ascii") as f:
            f.write("\n".join(lines) + "\n")


# --- programs and DLLs


class Module:
    """What the headers of a Windows program or DLL say."""

    def __init__(self, path):
        with open(path, "rb") as f:
            self.data = f.read()
        pe = self.number(60, 4)
        self.valid = self.data[:2] == b"MZ" and self.data[pe : pe + 4] == b"PE\0\0"
        if not self.valid:
            return
        self.machine = {0x14C: "i386", 0x8664: "x86_64"}.get(self.number(pe + 4, 2))
        self.is_dll = bool(self.number(pe + 22, 2) & 0x2000)
        self.directories = pe + 24 + (112 if self.number(pe + 24, 2) == 0x20B else 96)
        table = pe + 24 + self.number(pe + 20, 2)
        self.sections = [[self.number(table + 40 * i + at, 4) for at in (12, 16, 20)] for i in range(self.number(pe + 6, 2))]

    def number(self, at, size):
        return int.from_bytes(self.data[at : at + size], "little")

    def directory(self, index):
        """The offset in the file of one of the header's tables, or None."""
        return self.offset(self.number(self.directories + 8 * index, 4))

    def offset(self, address):
        for start, size, at in self.sections:
            if address and start <= address < start + size:
                return at + address - start
        return None

    def needs_32_bits(self):
        if not self.valid or self.machine != "i386":
            return False
        # .NET programs have the 32-bit form too, but run in 64 bits unless they say otherwise
        clr = self.directory(14)
        return clr is None or self.number(clr + 16, 4) & 3 != 1  # IL only, and 32 bits not required

    def imports(self):
        """The DLLs that have to be there for this one to load."""
        names, at = [], self.directory(1)
        while at is not None and self.number(at + 12, 4):
            name = self.offset(self.number(at + 12, 4))
            if name is None:
                break
            names.append(self.data[name : self.data.index(b"\0", name)].decode("latin-1").lower())
            at += 20
        return names


ARCHES = {"x86_64": ("system32", 64), "i386": ("syswow64", 32)}


def place_dlls(drive, dlls, enable32Bit):
    """Puts each DLL in the system folder of its kind; returns what was placed."""
    placed = []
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
            placed.append((name, module))
    return placed


def check_imports(drive, placed, wine):
    for name, module in placed:
        folder, bits = ARCHES[module.machine]
        system = {n.lower() for n in os.listdir(drive.find(["windows", folder]))}
        # (api-ms-win-... are only names, which Wine knows itself)
        missing = [n for n in dict.fromkeys(module.imports()) if n not in system and not n.startswith(("api-ms-", "ext-ms-"))]
        left_out = [n for n in missing if os.path.exists(os.path.join(wine, f"{module.machine}-windows", n))]
        if left_out:
            warn(f"dlls.\"{name}\" ({bits} bits) needs {', '.join(left_out)}, which the small Wine leaves out: add to wine.modules")
        if len(left_out) < len(missing):
            warn(f"dlls.\"{name}\" ({bits} bits) needs {', '.join(n for n in missing if n not in left_out)}, which Wine doesn't have: add to dlls or files")


def warn(message):
    # (a form that Nix shows even when it doesn't show what a build prints)
    print("@nix " + json.dumps({"action": "msg", "level": 1, "msg": f"micro-wine: warning: {message}"}), file=sys.stderr)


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
    check_imports(drive, place_dlls(drive, spec["dlls"], spec["enable32Bit"]), spec["wine"])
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

    registry(spec["registry"], prefix)
    dos = os.path.join(prefix, "dosdevices")
    os.mkdir(dos)
    os.symlink("../drive_c", os.path.join(dos, "c:"))
    os.symlink("/", os.path.join(dos, "z:"))
    with open(os.path.join(prefix, ".update-timestamp"), "w") as f:
        f.write("disable\n")  # keep Wine from filling the folder with its defaults
    with open(os.path.join(out, "program"), "w") as f:
        f.write("C:\\" + os.path.relpath(program, drive.root).replace("/", "\\"))
    with open(os.path.join(out, "binds"), "w") as f:
        for fields in drive.binds.values():
            f.write("\t".join(field or "-" for field in fields) + "\n")


main()
