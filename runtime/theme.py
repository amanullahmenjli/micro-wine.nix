"""Rewrites a theme of Windows Vista to 11 (.msstyles, version 4) as version 3, that of Windows XP,
which is the only one that Wine reads.

usage: theme.py <theme> <Wine's uxtheme.dll> <output>

Both have the same classes, parts, states and properties. Version 4 has them as numbers, and its
pictures as PNG; version 3 has them as text, and its pictures as bitmaps. The words of the text are
taken from Wine's own tables, so all that Wine has no word for is left out."""
import collections, os, re, struct, sys, zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pe import Module

ENUM, STRING, INT, BOOL, COLOR, MARGINS, FILE, SIZE, POSITION, RECT, FONT, INTLIST = 200, 201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211
BTNFACE, IMAGECOUNT, IMAGEFILE, BORDERCOLOR, FILLCOLOR, BGTYPE = 1616, 2401, 3001, 3801, 3802, 4001


# --- the theme that comes in

def properties(data):
    """The settings: (property, type, class, part, state, number of the text or picture, value)."""
    at = 0
    while at < len(data):
        name, kind, group, part, state, resource, _, size = struct.unpack_from("<8i", data, at)
        # a text or picture is elsewhere, and nothing follows
        size = 0 if resource else size
        yield name, kind, group, part, state, resource, data[at + 32 : at + 32 + size]
        at += 32 + (size + 7 & ~7)


def names(data):
    """The list of classes: texts that each start at a multiple of 4 bytes."""
    found, at = [], 0
    while at < len(data):
        end = at
        while data[end : end + 2] not in (b"\0\0", b""):
            end += 2
        if end > at:
            found.append(data[at:end].decode("utf-16-le"))
        at = end + 2 + 3 & ~3
    return found


def texts(module):
    """The texts of the string table, by number. Each resource has 16 of them."""
    found = {}
    for number, data in module.numbered_resources(6):
        at = 0
        for i in range(16):
            size = 2 * int.from_bytes(data[at : at + 2], "little")
            found[16 * (number - 1) + i] = data[at + 2 : at + 2 + size].decode("utf-16-le")
            at += 2 + size
    return found


def pixels(png):
    """A picture as its width, its height, and its lines from the top: blue, green, red, opacity."""
    at, parts = 8, collections.defaultdict(bytes)
    while at < len(png):
        size, kind = struct.unpack_from(">I4s", png, at)
        parts[kind] += png[at + 8 : at + 8 + size]
        at += 12 + size
    width, height, depth, color, _, _, interlaced = struct.unpack(">IIBBBBB", parts[b"IHDR"])
    if depth != 8 or color not in (2, 6) or interlaced:
        raise SystemExit(f"theme: a picture has a form that isn't known here (depth {depth}, colors {color})")
    pixel = 4 if color == 6 else 3
    data, stride, lines, above = zlib.decompress(parts[b"IDAT"]), width * pixel, [], bytes(width * pixel)
    for y in range(height):
        kind, line = data[y * (stride + 1)], bytearray(data[y * (stride + 1) + 1 : (y + 1) * (stride + 1)])
        for x in range(stride if kind else 0):
            left, up, corner = (line[x - pixel], above[x], above[x - pixel]) if x >= pixel else (0, above[x], 0)
            guess = min((left, up, corner), key=lambda value: abs(left + up - corner - value))
            line[x] = line[x] + (left, up, left + up >> 1, guess)[kind - 1] & 255
        above = bytes(line)
        whole = bytearray(b"\xff" * (4 * width))
        whole[0::4], whole[1::4], whole[2::4] = line[2::pixel], line[1::pixel], line[0::pixel]
        if pixel == 4:
            whole[3::4] = line[3::4]
        lines.append(whole)
    return width, height, lines


def bitmap(png):
    """A picture as a bitmap resource."""
    width, height, lines = pixels(png)
    # Wine mixes the lines of a picture that has nothing transparent when it stretches it. A single
    # pixel that is transparent by 1/255 is enough to have it drawn the other way, which is exact.
    if all(min(line[3::4]) == 255 for line in lines):
        lines[0][3] = 254
    return struct.pack("<IiiHHIIiiII", 40, width, height, 1, 32, 0, 0, 0, 0, 0, 0) + b"".join(reversed(lines))


# --- Wine's words

def wide(text, size):
    return text.encode("utf-16-le").ljust(2 * size, b"\0")


def wines_words(path):
    """Wine's words for properties, for values that have a name, and for parts and states."""
    module = Module(path)
    data = module.data

    def find(*pieces):
        """Where the first entries of a table are; between them are 8 bytes that can be anything."""
        found = [match.start() for match in re.finditer(b".{8}".join(map(re.escape, pieces)), data, re.S)]
        if len(found) != 1:
            raise SystemExit("theme: this version of Wine has its tables of words in another form")
        return found[0]

    def text(at, size):
        return data[at : at + 2 * size].decode("utf-16-le").split("\0")[0]

    # the name, its type, its number; sorted by name
    at = find("ACCENTCOLORHINT\0".encode("utf-16-le"))
    size = data.index("ACTIVEBORDER\0".encode("utf-16-le"), at) - at
    found = {}
    while text(at, 1).isalpha():
        kind, number = struct.unpack_from("<HH", data, at + size - 4)
        found[number], at = (kind, text(at, size // 2 - 2)), at + size
    # the property's number, the value, its name
    values, at = {}, find(struct.pack("<HH", 4001, 0) + wide("IMAGEFILE", 18))
    while text(at + 4, 18):
        values[struct.unpack_from("<HH", data, at)] = text(at + 4, 18)
        at += 40
    # where the table of a class is, and its name
    parts, at = {}, find(wide("BUTTON", 12), wide("CLOCK", 12)) - 8
    while text(at + 8, 12).isalpha() and module.offset(module.number(at, 8) - module.base):
        table, group = module.offset(module.number(at, 8) - module.base), parts.setdefault(text(at + 8, 12).lower(), {})
        while text(table + 4, 31):
            group.setdefault(struct.unpack_from("<HH", data, table), text(table + 4, 31))
            table += 66
        at += 32
    return found, values, parts


# --- the theme that goes out

def dll(resources):
    """A DLL with nothing but resources: (type, name) with their contents."""
    kinds = {}
    for (kind, name), data in resources.items():
        kinds.setdefault(kind, {})[name] = data
    order = lambda entries: sorted(entries, key=lambda name: (isinstance(name, int), name))
    # folders of 16 bytes and 8 for each entry: types, names, languages; then 16 bytes for each content
    count = len(resources)
    folders = 16 + 8 * len(kinds) + sum(16 + 8 * len(names) for names in kinds.values()) + 24 * count
    start, folder, lower, leaf = 0x1000, bytearray(), 16 + 8 * len(kinds), folders
    texts, contents = bytearray(), bytearray()
    texts_at = folders + 16 * count
    contents_at = texts_at + sum(2 + 2 * len(n) for n in [*kinds, *(name for names in kinds.values() for name in names)] if isinstance(n, str))
    contents_at = contents_at + 7 & ~7

    def header(entries):
        named = sum(isinstance(name, str) for name in entries)
        return struct.pack("<IIHHHH", 0, 0, 0, 0, named, len(entries) - named)

    def entry(name, to):
        if isinstance(name, str):
            at = 1 << 31 | texts_at + len(texts)
            texts.extend(struct.pack("<H", len(name)) + name.encode("utf-16-le"))
            name = at
        return struct.pack("<II", name, to)

    second, third, leaves = bytearray(), bytearray(), bytearray()
    third_at = lower + sum(16 + 8 * len(names) for names in kinds.values())
    folder += header(kinds)
    for kind in order(kinds):
        folder += entry(kind, 1 << 31 | lower + len(second))
        second += header(kinds[kind])
        for name in order(kinds[kind]):
            data = kinds[kind][name]
            second += entry(name, 1 << 31 | third_at + len(third))
            third += header([0]) + entry(0, leaf + len(leaves))
            leaves += struct.pack("<IIII", start + contents_at + len(contents), len(data), 0, 0)
            contents += data + bytes(-len(data) % 8)
    section = bytes(folder + second + third + leaves + texts)
    section = section.ljust(contents_at, b"\0") + contents
    raw = len(section) + 511 & ~511
    pages = len(section) + 4095 & ~4095
    head = b"MZ".ljust(60, b"\0") + struct.pack("<I", 64) + b"PE\0\0"
    head += struct.pack("<HHIIIHH", 0x8664, 1, 0, 0, 0, 240, 0x2022)
    head += struct.pack("<HBBIIIIIQIIHHHHHHIIIIHHQQQQII", 0x20B, 14, 0, 0, raw, 0, 0, start, 0x180000000, 4096, 512, 6, 0, 0, 0, 6, 0, 0,
                        start + pages, 512, 0, 2, 0x160, 1 << 20, 4096, 1 << 20, 4096, 0, 16)
    head += b"".join(struct.pack("<II", *((start, len(section)) if i == 2 else (0, 0))) for i in range(16))
    head += struct.pack("<8sIIIIIIHHI", b".rsrc", len(section), start, raw, 512, 0, 0, 0, 0, 0x40000040)
    return head.ljust(512, b"\0") + section.ljust(raw, b"\0")


def adapt(name, parts, pictures, system):
    """Wine draws some controls with other parts than Windows does. Those get the look of the ones
    that Windows uses."""
    if name == "combobox" and any(part == 6 for part, _ in parts):
        # the arrow: Windows has one without a box around it at the right side of a text
        for place in [place for place in parts if place[0] == 1]:
            del parts[place]
        parts.update({(1, state): entries for (part, state), entries in parts.items() if part == 6})
    number = lambda entries, name: int.from_bytes(entries.get(name, (0, 0, b""))[2], "little")
    border = parts.get((6, 0), {})
    if name == "edit" and IMAGEFILE in border and BGTYPE not in parts.get((1, 0), {}) and number(parts.get((0, 0), {}), BGTYPE) == 1:
        # the frame of a text box: Windows has a picture of it for each state, and Wine draws a line
        # around the part for the text, which has other states
        width, height, lines = pixels(pictures[border[IMAGEFILE][1]])
        each = height // max(number(border, IMAGECOUNT), 1)
        for state, picture in {1: 1, 2: 2, 3: 1, 4: 4, 5: 3, 6: 1, 7: 1}.items():
            blue, green, red, _ = lines[(picture - 1) * each][width // 2 * 4 :][:4]
            entries = parts[1, state] = dict(parts.get((1, state), {}))
            entries[BORDERCOLOR] = COLOR, 0, bytes([red, green, blue, 0])
            # between the line and the text, the color behind the text
            if state in (4, 6) and BTNFACE in system:
                entries[FILLCOLOR] = system[BTNFACE]


def convert(theme, uxtheme):
    module = Module(theme)
    resource = lambda kind, name=None: next(module.resources(kind, name))
    if not module.valid or (version := next(module.resources("PACKTHEM_VERSION"), b"")) != b"\4\0":
        raise SystemExit(f"theme: {theme} isn't a theme of version 4 ({'version ' + str(int.from_bytes(version, 'little')) if module.valid and version else 'no version'})")
    words, values, parts = wines_words(uxtheme)
    classes, strings = names(resource("CMAP")), texts(module)
    # which class another is based on; the first few of the list, about the file itself, aren't counted
    count, *bases = struct.unpack(f"<{len(resource('BCMAP')) // 4}i", resource("BCMAP"))
    skipped = len(classes) - count
    given = collections.defaultdict(dict)
    for name, kind, group, part, state, number, value in properties(resource("VARIANT")):
        given[group].setdefault((part, state), {})[name] = kind, number, value
    pictures = {number: data for number, data in module.numbered_resources("IMAGE")}
    used = set()

    def text(name, kind, number, value):
        """What stands behind the "=" in version 3, or None if Wine can't have it."""
        if kind == FILE:
            if number in pictures:
                used.add(number)
                return f"{number}.bmp"
            return None
        if kind in (FONT, STRING):
            return strings.get(number) if number else value.decode("utf-16-le").rstrip("\0")
        numbers = [v for v, in struct.iter_unpack("<i", value)]
        if kind == ENUM:
            return values.get((name, numbers[0]))
        if kind == BOOL:
            return "True" if numbers[0] else "False"
        if kind == COLOR:
            return " ".join(str(c) for c in value[:3])
        if kind == INTLIST:
            return ", ".join(str(n) for n in numbers[1:])
        # (Wine reads "-5" as 5)
        return ", ".join(str(max(n, 0)) for n in numbers) if kind in (INT, SIZE, POSITION, MARGINS, RECT) else None

    system = next((given[i].get((0, 0), {}) for i, name in enumerate(classes) if name.lower() == "sysmetrics"), {})
    lines, missing = [], collections.Counter()
    for index, name in enumerate(classes):
        # without dark mode, which is a third of the pictures: those that ask for it get the normal look
        if index < skipped or name.startswith("DarkMode"):
            continue
        # Wine doesn't know that a class can be based on another, so each has all of it
        whole, at, chain = {}, index, []
        while at >= skipped and at not in chain:
            chain.append(at)
            at = bases[at - skipped] + skipped if bases[at - skipped] >= 0 else -1
        for at in reversed(chain):
            for place, entries in given[at].items():
                whole.setdefault(place, {}).update(entries)
        kind = name.rpartition("::")[2].lower()
        adapt(kind, whole, pictures, system)
        known = parts.get(kind, {})
        for (part, state), entries in sorted(whole.items()):
            title = name
            if part and (part, 0) not in known or state and (part, state) not in known:
                missing[f"{name} {part}" + (f" ({state})" if state else "")] += 1
                continue
            title += f".{known[part, 0]}" if part else ""
            title += f"({known[part, state]})" if state else ""
            section = []
            for number, (kind, *rest) in sorted(entries.items()):
                if words.get(number, (None,))[0] == kind and (value := text(number, kind, *rest)) is not None:
                    section.append(f"{words[number][1]} = {value}")
            if section:
                lines += [f"[{title}]", *section, ""]
    listed = lambda *names: "".join(name + "\0" for name in names).encode("utf-16-le") + b"\0\0"
    out = {
        ("PACKTHEM_VERSION", 1): b"\3\0",
        # what Wine calls its own, so that settings for that fit this too
        ("COLORNAMES", 1): listed("Blue"),
        ("SIZENAMES", 1): listed("NormalSize"),
        ("FILERESNAMES", 1): listed("THEME_INI"),
        ("TEXTFILE", "THEMES_INI"): "[documentation]\r\nDisplayName = Aero\r\n".encode("utf-16-le"),
        ("TEXTFILE", "THEME_INI"): "\r\n".join(lines).encode("utf-16-le"),
    }
    for number in sorted(used):
        out[2, f"{number}_BMP"] = bitmap(pictures[number])
    return out, missing


if __name__ == "__main__":
    out, missing = convert(sys.argv[1], sys.argv[2])
    with open(sys.argv[3], "wb") as f:
        f.write(dll(out))
    print(f"theme: {len(out) - 6} pictures; Wine has no words for {len(missing)} parts and states")
