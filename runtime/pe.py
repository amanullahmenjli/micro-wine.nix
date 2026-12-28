"""Reads what Windows programs and DLLs say about themselves (PE files, .NET metadata, and the
registration that Wine's DLLs carry)."""
import json, os, re, subprocess, uuid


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
        self.is_wines = self.data[64:80] == b"Wine builtin DLL"
        wide = self.number(pe + 24, 2) == 0x20B
        self.pointer = 8 if wide else 4
        self.base = self.number(pe + 24 + (24 if wide else 28), self.pointer)
        self.directories = pe + 24 + (112 if wide else 96)
        table = pe + 24 + self.number(pe + 20, 2)
        self.sections = [[self.number(table + 40 * i + at, 4) for at in (12, 16, 20)] for i in range(self.number(pe + 6, 2))]

    def named_sections(self):
        pe = self.number(60, 4)
        table = pe + 24 + self.number(pe + 20, 2)
        for i in range(self.number(pe + 6, 2)):
            yield self.data[table + 40 * i : table + 40 * i + 8].rstrip(b"\0").decode("latin-1"), self.number(table + 40 * i + 20, 4)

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

    def text(self, address):
        at = self.offset(address)
        return "" if at is None else self.data[at : self.data.index(b"\0", at)].decode("latin-1")

    def is_program_with_windows(self):
        return self.valid and not self.is_dll and self.number(self.number(60, 4) + 24 + 68, 2) == 2

    def imports(self):
        """The DLLs that have to be there for this one to load, each with the functions it takes from
        it: names, or numbers for those without."""
        found, at = {}, self.directory(1)
        while at is not None and self.number(at + 12, 4):
            functions = found.setdefault(self.text(self.number(at + 12, 4)).lower(), [])
            entry = self.offset(self.number(at, 4) or self.number(at + 16, 4))
            while entry is not None and self.number(entry, self.pointer):
                value = self.number(entry, self.pointer)
                functions.append(value & 0xFFFF if value >> (8 * self.pointer - 1) else self.text(value + 2))
                entry += self.pointer
            at += 20
        return found

    def loaders(self):
        """Where the program keeps the addresses of the functions that load a DLL by its name, each
        with how long the letters of that name are."""
        found, at = {}, self.directory(1)
        while at is not None and self.number(at + 12, 4):
            entry, place = self.offset(self.number(at, 4) or self.number(at + 16, 4)), self.base + self.number(at + 16, 4)
            while entry is not None and self.number(entry, self.pointer):
                value = self.number(entry, self.pointer)
                name = "" if value >> (8 * self.pointer - 1) else self.text(value + 2)
                if re.fullmatch(r"LoadLibrary(Ex)?[AW]", name):
                    found[place] = 2 if name.endswith("W") else 1
                entry, place = entry + self.pointer, place + self.pointer
            at += 20
        return found

    def loads(self, path):
        """The DLLs that the code loads by a fixed name, and how many calls have another. The calls
        are found with rizin."""
        loaders = self.loaders()
        if not loaders:
            return [], 0
        calls = {}
        for place, answer in zip(loaders, rizin(path, [f"axtj @ {place}" for place in loaders])):
            calls.update({ref["from"]: loaders[place] for ref in answer if "call" in str(ref.get("opcode", ref.get("type", ""))).lower()})
        names, unknown = [], 0
        for size, before in zip(calls.values(), rizin(path, [f"pdj -8 @ {at}" for at in calls])):
            address = self.argument(before)
            at = address and self.offset(address - self.base)
            name = at and re.match(rb"(?:[\x20-\x7e]%s)+" % (b"\0" * (size - 1)), self.data[at : at + 520])
            if name:
                names.append(re.split(r"[\\/]", name[0].replace(b"\0", b"").decode("ascii"))[-1].lower())
            else:
                unknown += 1
        return [n if "." in n else n + ".dll" for n in dict.fromkeys(names)], unknown

    def argument(self, before):
        """The address that the instructions before a call give it as the first argument, if fixed."""
        for step in reversed(before):
            text = step.get("opcode", "")
            if re.match(r"(call|jmp|ret)", text):
                return None
            if self.pointer == 8:
                # in rcx
                if re.match(r"(lea|mov)\s+[re]cx\b", text):
                    return step.get("ptr") if text.startswith("lea") else None
            elif text.startswith("push"):
                # the last one pushed
                return step.get("ptr", step.get("val")) if re.fullmatch(r"push\s+(0x)?[0-9a-f]+", text) else None
        return None

    def later_imports(self):
        """The DLLs that are loaded when they are first used."""
        found, at = [], self.directory(13)
        while at is not None and self.number(at + 4, 4):
            # (old compilers wrote addresses in memory instead of relative ones)
            name = self.number(at + 4, 4) - (0 if self.number(at, 4) & 1 else self.base)
            found.append(self.text(name).lower())
            at += 32
        return found

    def mentions(self):
        """The names of DLLs anywhere in the file: those that the code loads itself are among them."""
        found = re.findall(rb"[\w.-]{2,40}\.dll\b", self.data, re.I | re.A)
        found += [name.replace(b"\0", b"") for name in re.findall(rb"(?:[\w.-]\0){2,40}\.\0d\0l\0l\0", self.data, re.I | re.A)]
        return {name.decode("ascii").lower().lstrip(".") for name in found}

    def exports(self):
        """The functions that other programs can take from this DLL, by name and by number."""
        at = self.directory(0)
        if at is None:
            return set()
        first, count = self.number(at + 16, 4), self.number(at + 20, 4)
        addresses, names = self.offset(self.number(at + 28, 4)), self.offset(self.number(at + 32, 4))
        found = {first + i for i in range(count) if self.number(addresses + 4 * i, 4)}
        return found | {self.text(self.number(names + 4 * i, 4)) for i in range(self.number(at + 24, 4))}

    def forwards(self):
        """The DLLs to which this one passes some of its functions on."""
        at = self.directory(0)
        if at is None:
            return []
        start = self.number(self.directories, 4)
        end = start + self.number(self.directories + 4, 4)
        addresses = self.offset(self.number(at + 28, 4))
        found = {}
        for i in range(self.number(at + 20, 4)):
            address = self.number(addresses + 4 * i, 4)
            # (instead of a function, the text "dll.function" in the table itself)
            if start <= address < end:
                found[self.text(address).rpartition(".")[0].lower()] = None
        return [name if re.search(r"\.(dll|drv|exe|cpl|ocx|sys)$", name) else name + ".dll" for name in found]

    # --- .NET

    def net(self):
        """What a .NET program refers to: other assemblies, and native functions by their DLL."""
        clr = self.directory(14) if self.valid else None
        root = clr and self.offset(self.number(clr + 8, 4))
        if not root:
            return [], {}
        at = root + 16 + self.number(root + 12, 4)
        streams, count, at = {}, self.number(at + 2, 2), at + 4
        for _ in range(count):
            name = self.data[at + 8 : self.data.index(b"\0", at + 8)]
            streams[name] = root + self.number(at, 4)
            at += 8 + (len(name) + 4 & ~3)
        tables = streams.get(b"#~", streams.get(b"#-"))
        heap = streams[b"#Strings"]
        heaps, valid = self.number(tables + 6, 1), self.number(tables + 8, 8)
        at, rows = tables + 24, {}
        for table in range(64):
            if valid >> table & 1:
                rows[table], at = self.number(at, 4), at + 4
        wide = {"S": heaps & 1, "G": heaps & 2, "B": heaps & 4}

        def width(column):
            if isinstance(column, int):
                return column
            if isinstance(column, str):
                return 4 if wide[column] else 2
            bits, targets = column
            return 4 if max(rows.get(t, 0) for t in targets) >= 1 << 16 - bits else 2

        found = {}
        for table, columns in enumerate(NET_TABLES):
            widths = [width(c) for c in columns]
            if table in (0x1A, 0x1C, 0x23):
                found[table] = []
                for row in range(rows.get(table, 0)):
                    values, cell = [], at + row * sum(widths)
                    for size in widths:
                        values.append(self.number(cell, size))
                        cell += size
                    found[table].append(values)
            at += rows.get(table, 0) * sum(widths)
        string = lambda index: self.data[heap + index : self.data.index(b"\0", heap + index)].decode("utf-8", "replace")
        functions = {}
        for _, _, name, scope in found[0x1C]:
            dll = string(found[0x1A][scope - 1][0]).lower()
            if not dll:
                continue  # a function in the file itself, as C++ has them
            functions.setdefault(dll if "." in dll else dll + ".dll", []).append(string(name))
        return [string(row[6]) for row in found[0x23]], functions

    # --- COM

    def guids(self):
        """Everything that can be a GUID: 16 bytes at a multiple of 4, or written out."""
        data = self.data
        found = {data[at : at + 16] for at in range(0, len(data) - 15, 4)}
        form = rb"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}"
        written = re.findall(form, data, re.I) + [w.replace(b"\0", b"") for w in re.findall(rb"(?:[0-9a-fA-F-]\0){36}", data)]
        for text in written:
            try:
                found.add(uuid.UUID(text.decode("ascii")).bytes_le)
            except ValueError:
                pass
        return found

    def words(self):
        """The dotted names in a file, such as Scripting.FileSystemObject."""
        plain = re.findall(rb"\w+(?:\.\w+)+", self.data, re.A)
        wide = re.findall(rb"(?:[\w.]\0){5,}", self.data, re.A)
        return {w.decode("ascii").lower() for w in plain} | {w.replace(b"\0", b"").decode("ascii").lower() for w in wide}

    def resources(self, kind, called=None):
        """The resources of a type (its name or number), all of them or those with a name."""
        return (data for name, data in self.numbered_resources(kind) if called in (None, name))

    def numbered_resources(self, kind):
        """The same, each with its name or number."""
        root = self.directory(2)
        if root is None:
            return

        def entries(at):
            for i in range(self.number(at + 12, 2) + self.number(at + 14, 2)):
                name, to = self.number(at + 16 + 8 * i, 4), self.number(at + 20 + 8 * i, 4)
                if name >> 31:
                    text = root + (name & 0x7FFFFFFF)
                    name = self.data[text + 2 : text + 2 + 2 * self.number(text, 2)].decode("utf-16-le", "replace")
                yield name, root + (to & 0x7FFFFFFF)

        for name, types in entries(root):
            if name == kind:
                for own_name, names in entries(types):
                    for _, leaf in entries(names):
                        start = self.offset(self.number(leaf, 4))
                        yield own_name, self.data[start : start + self.number(leaf + 4, 4)]


# The columns of the metadata tables up to AssemblyRef: a size, a heap (Strings, GUID, Blob), or a row
# of other tables with the bits that say which.
_TYPE, _METHOD = (2, (2, 1, 0x1B)), (1, (6, 0xA))
_ATTRIBUTED = (5, (6, 4, 1, 2, 8, 9, 0xA, 0, 0xE, 0x17, 0x14, 0x11, 0x1A, 0x1B, 0x20, 0x23, 0x26, 0x27, 0x28, 0x2A, 0x2C, 0x2B))
_row = lambda table: (0, (table,))
NET_TABLES = [
    (2, "S", "G", "G", "G"), ((2, (0, 0x1A, 0x23, 1)), "S", "S"), (4, "S", "S", _TYPE, _row(4), _row(6)), (_row(4),),
    (2, "S", "B"), (_row(6),), (4, 2, 2, "S", "B", _row(8)), (_row(8),), (2, 2, "S"), (_row(2), _TYPE),
    ((3, (2, 1, 0x1A, 6, 0x1B)), "S", "B"), (2, (2, (4, 8, 0x17)), "B"), (_ATTRIBUTED, (3, (6, 0xA)), "B"), ((1, (4, 8)), "B"),
    (2, (2, (2, 6, 0x20)), "B"), (2, 4, _row(2)), (4, _row(4)), ("B",), (_row(2), _row(0x14)), (_row(0x14),), (2, "S", _TYPE),
    (_row(2), _row(0x17)), (_row(0x17),), (2, "S", "B"), (2, _row(6), (1, (0x14, 0x17))), (_row(2), _METHOD, _METHOD), ("S",), ("B",),
    (2, (1, (4, 6)), "S", _row(0x1A)), (4, _row(4)), (4, 4), (4,), (4, 2, 2, 2, 2, 4, "B", "S", "S"), (4,), (4, 4, 4),
    (2, 2, 2, 2, 4, "B", "S", "S", "B"),
]


def rizin(path, commands):
    """What rizin answers to commands about a program, each a JSON list. It only looks for what the
    code refers to, which takes a moment, not for functions and variables."""
    if not commands:
        return []
    run = ["rizin", "-N", "-q", "-e", "scr.color=0", "-c", "aar"]
    for command in commands:
        run += ["-c", "echo next-answer", "-c", command]
    output = subprocess.run([*run, path], capture_output=True, text=True, errors="replace", check=True).stdout
    answers = []
    for part in output.split("next-answer")[1:]:
        text = part.strip()
        answers.append(json.loads(text) if text.startswith("[") else [])
    return answers


def api_sets(path):
    """What the alias names of DLLs (api-ms-win-...) stand for, from apisetschema.dll."""
    module = Module(path)
    table = next(at for name, at in module.named_sections() if name == ".apiset")
    number = lambda at: module.number(table + at, 4)
    text = lambda at, size: module.data[table + at : table + at + size].decode("utf-16-le").lower()
    found = {}
    for i in range(number(12)):
        entry = number(16) + 24 * i
        hosts = number(entry + 16)
        # without the last number, which programs may have in another version
        found[text(number(entry + 4), number(entry + 12))] = text(number(hosts + 12), number(hosts + 16)) if number(entry + 20) else None
    return found


def host_of(name, sets):
    """The DLL that a name stands for, or None if it is an alias that nothing answers to."""
    if not name.startswith(("api-ms-", "ext-ms-")):
        return name
    return sets.get(name.removesuffix(".dll").rpartition("-")[0]) or None


def registrations(module):
    """The text with which one of Wine's DLLs registers itself."""
    return [text.decode("latin-1").rstrip("\0") for text in module.resources("WINE_REGISTRY")]


def rgs_entries(text, path):
    """The registry that such a text describes, as nested dictionaries with "@" for default values."""
    tokens = re.findall(r"'(?:[^']|'')*'|[{}=]|[^\s{}=']+", text.replace("%MODULE%", path))
    plain = lambda token: token[1:-1].replace("''", "'") if token.startswith("'") else token
    position = 0

    def value():
        nonlocal position
        kind, text = tokens[position + 1], plain(tokens[position + 2])
        position += 3
        if kind == "d":
            return int(text, 16 if text.lower().startswith("0x") else 10)
        return {"_type": "micro-wine-reg", "kind": "binary", "value": text} if kind == "b" else text

    def folder():
        nonlocal position
        entries = {}
        while position < len(tokens) and tokens[position] != "}":
            word = tokens[position]
            if word in ("NoRemove", "ForceRemove", "Delete", "val"):
                position += 1
            name = plain(tokens[position])
            position += 1
            given = value() if position < len(tokens) and tokens[position] == "=" else None
            if word == "val":
                entries[name] = given
                continue
            inner = entries.setdefault(name, {})
            if given is not None:
                inner["@"] = given
            if position < len(tokens) and tokens[position] == "{":
                position += 1
                merge(inner, folder())
                position += 1
        return entries

    return folder()


def merge(into, entries):
    for name, item in entries.items():
        if isinstance(item, dict) and "_type" not in item and isinstance(into.get(name), dict):
            merge(into[name], item)
        else:
            into[name] = item


def classes(folder):
    """The COM classes that the DLLs of a folder register: (class, its name, program IDs, DLL)."""
    for name in sorted(os.listdir(folder)):
        module = Module(os.path.join(folder, name))
        for text in registrations(module) if module.valid else []:
            root = rgs_entries(text, name).get("HKCR", {})
            for clsid, entry in root.get("CLSID", {}).items():
                if not isinstance(entry, dict) or not re.fullmatch(r"\{[0-9a-fA-F-]{36}\}", clsid):
                    continue
                ids = [entry[k]["@"] for k in ("ProgId", "VersionIndependentProgId") if "@" in entry.get(k, {})]
                yield clsid.upper(), entry.get("@") or clsid, ids, name.lower()
