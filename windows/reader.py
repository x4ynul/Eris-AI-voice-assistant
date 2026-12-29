"""The text of a document, read on this PC. The same as Sources/Reader.swift. A file can come from anybody: everything about it has a limit, nothing is fetched for it, and nothing in it runs.

shortcut: no PDF, because neither Python nor the packages here can read one. Add it when a package that can is worth its size."""
import datetime, difflib, os, re, stat, struct, time, zipfile, zlib
from dataclasses import dataclass, field
from xml.parsers import expat
import wakeword

LARGEST = 50_000_000  # bytes. Of plain text, only the beginning is read
UNPACKED = 60_000_000  # bytes that one file may turn into
MOST_SHARED = 1_000_000  # texts of a table
MOST_LINES = 3000  # of each, to compare
IS_AWAY = 0x400000 | 0x1000  # FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS and OFFLINE: opening it would download it
_PLAIN = ("txt", "text", "md", "markdown", "csv", "tsv")
_DAMAGED = "it is damaged"


class Trouble(Exception):
    """Follows "I can't read it: "."""


@dataclass
class Found:
    text: str
    is_cut: bool = False
    sums: list = field(default_factory=list)  # of the columns of a table


def _kind(path):
    return os.path.splitext(path)[1][1:].lower()


def can_read(path):
    return _kind(path) in (*_PLAIN, "docx", "xlsx")


def read(path, most=200_000):
    """most is in letters."""
    kind = _kind(path)
    if not can_read(path):
        raise Trouble("I can't read PDF files on Windows by myself" if kind == "pdf" else "I don't know that kind of file")
    try:
        about = os.lstat(path)
        if not stat.S_ISREG(about.st_mode):
            raise Trouble("I'm not allowed to open it" if stat.S_ISLNK(about.st_mode) else "it isn't an ordinary file")
        if getattr(about, "st_file_attributes", 0) & IS_AWAY:
            raise Trouble("it is only in the cloud so far")
        with open(os.open(path, os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)), "rb") as file:
            size = os.fstat(file.fileno()).st_size
            if kind in _PLAIN:
                data = file.read(most * 4)
                found = Found(_plain(data, size > len(data)), size > len(data))
            elif size > LARGEST:
                raise Trouble("it is too large")
            else:
                found = (_docx if kind == "docx" else _xlsx)(_Zip(file), most)
    except (OSError, ValueError) as problem:
        if isinstance(problem, FileNotFoundError):
            raise Trouble("it isn't there") from None
        raise Trouble("I'm not allowed to open it" if isinstance(problem, OSError) else _DAMAGED) from None
    if len(found.text) > most:
        found.text, found.is_cut = found.text[:most], True
    return found


def _plain(data, is_cut):
    if data[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return data.decode("utf-16", "replace")
    if b"\0" in data[:10_000]:
        raise Trouble("it isn't text")
    for cut in range(4 if is_cut else 1):  # cut in the middle of a letter
        try:
            return data[:len(data) - cut].decode("utf-8-sig")
        except UnicodeDecodeError:
            pass
    return data.decode("cp1252", "replace")


class _Zip:
    """The parts of a document, with a limit on what they may turn into."""
    def __init__(self, file):
        try:
            self._zip = zipfile.ZipFile(file)
        except (zipfile.BadZipFile, NotImplementedError, struct.error, ValueError, OSError):
            raise Trouble(_DAMAGED) from None
        self.names, self._room, parts = set(self._zip.namelist()), UNPACKED, self._zip.infolist()
        self.is_odd = len(parts) != len(self.names) or any(one.external_attr >> 28 == 0xA or one.orig_filename != one.filename for one in parts)  # a link, a name twice, or one that hides something
        if any(one.flag_bits & 1 for one in self._zip.infolist()):
            raise Trouble("it needs a password")

    def part(self, name):
        if name not in self.names:
            raise Trouble(_DAMAGED)
        one = self._zip.getinfo(name)
        if one.file_size > self._room:
            raise Trouble("it unpacks to far too much")
        self._room -= one.file_size
        if one.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
            raise Trouble(_DAMAGED)
        try:
            with self._zip.open(one) as part:
                data = part.read(one.file_size + 1)
        except (zipfile.BadZipFile, NotImplementedError, RuntimeError, EOFError, zlib.error, struct.error, ValueError, OSError):
            raise Trouble(_DAMAGED) from None
        if len(data) != one.file_size:
            raise Trouble(_DAMAGED)
        return data


class _Enough(Exception):
    pass


def _parse(data, start, text=lambda words: None, end=lambda tag: None):
    """Goes through XML. One that defines words of its own is refused: no document needs that, and it can grow without end or point to other files."""
    def refuse(*_):
        raise Trouble(_DAMAGED)
    parser = expat.ParserCreate(namespace_separator=" ")
    parser.buffer_text = True
    parser.StartDoctypeDeclHandler = parser.EntityDeclHandler = parser.ExternalEntityRefHandler = refuse
    parser.StartElementHandler = lambda tag, about: start(tag.rpartition(" ")[2], about)
    parser.CharacterDataHandler, parser.EndElementHandler = text, lambda tag: end(tag.rpartition(" ")[2])
    try:
        parser.Parse(data, True)
    except _Enough:
        return True
    except (expat.ExpatError, LookupError, ValueError):
        raise Trouble(_DAMAGED) from None
    return False


def _docx(zip, most):
    name = "word/document.xml" if "word/document.xml" in zip.names else next((name for name in sorted(zip.names) if re.fullmatch(r"word/document\d*\.xml", name)), None)
    if not name:
        raise Trouble(_DAMAGED)
    parts, size, is_text, cells, skipped = [], 0, False, 0, 0

    def add(more):
        nonlocal size
        parts.append(more)
        size += len(more)

    def start(tag, _):
        nonlocal is_text, cells, skipped
        if tag == "Fallback":  # the same once more, for old programs
            skipped += 1
        elif tag == "t":
            is_text = True
        elif tag in ("tab", "br", "cr"):
            add("\t" if tag == "tab" else "\n")
        elif tag == "tc":
            cells += 1
        if size > most:
            raise _Enough

    def end(tag):
        nonlocal is_text, cells, skipped
        if tag == "Fallback":
            skipped -= 1
        elif tag == "t":
            is_text = False
        elif tag == "p":
            add(" " if cells else "\n")
        elif tag == "tc":
            cells -= 1
            add("\t")
        elif tag == "tr":
            add("\n")
    is_cut = _parse(zip.part(name), start, lambda words: add(words) if is_text and not skipped else None, end)
    return Found("".join(parts), is_cut)


def _xlsx(zip, most):
    sheets, targets, shared, formats, styles, is_1904, is_cut = [], {}, [], {}, [], False, False

    def book(tag, about):
        nonlocal is_1904
        if tag == "sheet" and len(sheets) < 100:
            sheets.append((about.get("name", ""), next((value for key, value in about.items() if key.endswith(" id")), "")))
        if tag == "workbookPr":
            is_1904 = about.get("date1904") in ("1", "true")
    _parse(zip.part("xl/workbook.xml"), book)

    def link(tag, about):
        if tag == "Relationship" and about.get("Target") and len(targets) < 10_000:
            targets[about.get("Id")] = about["Target"][1:] if about["Target"].startswith("/") else "xl/" + about["Target"]
    _parse(zip.part("xl/_rels/workbook.xml.rels"), link)
    if "xl/sharedStrings.xml" in zip.names:
        one, is_text, hidden = [], False, 0

        def start(tag, _):
            nonlocal is_text, hidden
            if tag == "si":
                if len(shared) >= MOST_SHARED:
                    raise _Enough
                one.clear()
            hidden += tag == "rPh"
            is_text = tag == "t" and not hidden

        def end(tag):
            nonlocal is_text, hidden
            if tag == "si":
                shared.append("".join(one))
            hidden -= tag == "rPh"
            is_text = False
        is_cut = _parse(zip.part("xl/sharedStrings.xml"), start, lambda words: one.append(words) if is_text else None, end)
    if "xl/styles.xml" in zip.names:
        is_used = False

        def style(tag, about):
            nonlocal is_used
            if tag == "numFmt":
                formats[about.get("numFmtId")] = about.get("formatCode", "")
            is_used = is_used or tag == "cellXfs"
            if tag == "xf" and is_used and len(styles) < 100_000:
                styles.append(look(about.get("numFmtId", ""), formats))

        def over(tag):
            nonlocal is_used
            is_used = is_used and tag != "cellXfs"
        _parse(zip.part("xl/styles.xml"), style, end=over)
    lines, size, sums = [], 0, []
    for name, id in sheets:
        if targets.get(id) not in zip.names:
            continue
        if size > most:
            is_cut = True
            break
        lines.append(("\n" if lines else "") + f"Sheet: {name}\n")
        row, at, kind, shape, value, is_value, titles, totals = [], 0, "", "", [], False, {}, {}
        numbers, label, count, has_numbers, has_titles, unclear = [], "", 0, False, False, set()

        def start(tag, about):
            nonlocal row, at, kind, shape, value, is_value, numbers, label, count
            if tag == "row":
                row, numbers, label, count = [], [], "", 0
            elif tag == "c":
                at = min(column(about["r"]) if "r" in about else len(row), len(row) + 50)  # one far to the right must not cost much
                kind, value, style = about.get("t", "n"), [], about.get("s", "")
                shape = styles[int(style)] if style.isdecimal() and int(style) < len(styles) else ""
            elif tag in ("v", "t"):
                is_value = True
            if size > most:
                raise _Enough

        def end(tag):
            nonlocal is_value, size, label, count, has_numbers, has_titles
            if tag in ("v", "t"):
                is_value = False
            elif tag == "c":
                words = "".join(value)
                if kind == "s":
                    words = shared[int(words)] if words.isdecimal() and int(words) < len(shared) else ""
                elif kind == "b":
                    words = "yes" if words == "1" else "no"
                elif kind == "n":
                    try:
                        number = float(words)
                    except ValueError:
                        number = None
                    if number is not None and abs(number) != float("inf") and number == number:
                        words = day(number, is_1904) if shape == "day" else span(number) if shape == "span" else f"{number:.15g}"
                        if not shape:
                            numbers.append((at, number))
                if kind != "n" and words:
                    titles.setdefault(at, words)
                    label, count = label or words, count + 1
                size += at - len(row) + len(words) + 1  # already here, because one row alone can be without end
                row.extend([""] * (at - len(row)))
                row.append(" ".join(words.splitlines()))
            elif tag == "row":
                # Years above the columns are their names, and a row with a total is not counted again.
                if not has_numbers and not has_titles and numbers and all(1900 <= number <= 2100 and number == int(number) for _, number in numbers):
                    if len(numbers) > 1 and all(abs(numbers[i + 1][1] - numbers[i][1]) == 1 for i in range(len(numbers) - 1)):
                        titles.update((at, str(int(number))) for at, number in numbers)
                    else:
                        unclear.update(at for at, _ in numbers)  # a year, or an amount?
                elif not is_total(label):
                    for place, number in numbers:
                        totals.setdefault(place, []).append(number)
                has_numbers, has_titles = has_numbers or bool(numbers), has_titles or count > 1
                lines.append("\t".join(row) + "\n")
                size += 1
        was_cut = _parse(zip.part(targets[id]), start, lambda words: value.append(words) if is_value else None, end)
        if was_cut:
            lines.append("\t".join(row))
            is_cut = True
        else:  # of a part, a sum would be wrong
            many = sorted((at, numbers) for at, numbers in totals.items() if at not in unclear and len(numbers) > 1 and abs(sum(numbers)) < float("inf"))[:30]
            sums += [f"{name}, column {letters(at)}" + (f" “{titles[at][:60]}”" if at in titles else "") + f": {round(sum(numbers), 6):.15g} from {len(numbers)} numbers" for at, numbers in many]
    return Found("".join(lines), is_cut, sums)


def column(place):
    """"C7" gives 2."""
    count = 0
    for letter in re.match("[A-Z]{0,3}", place.upper())[0]:
        count = count * 26 + ord(letter) - 64
    return max(count - 1, 0)


def letters(at):
    return (letters(at // 26 - 1) if at >= 26 else "") + chr(65 + at % 26)


def look(id, formats):
    """What a number stands for, by its format: "day", "span" or "". [h]:mm counts hours, also more than a day."""
    if id not in formats:
        return "span" if id == "46" else "day" if id.isdecimal() and (14 <= int(id) <= 22 or int(id) in (45, 47)) else ""
    if re.search(r"\[(?:h+|m+|s+)\]", formats[id], re.I):
        return "span"
    signs = re.sub(r'"[^"]*"|\[[^\]]*\]|\\.', "", formats[id].lower())
    return "day" if re.search("[dmyhs]", signs) and not re.search(r"[cfi-lnoqrt-xz]", signs) else ""  # "Standard" is not a date


def is_total(label):
    return bool(re.match(r"^(?:(?:grand|sub|net|overall|running|final|total) ?)*(?:totals?|subtotals?|sum|gesamt|gesamtsumme|gesamtbetrag|summe|zwischensumme|somme|suma|totale|totaal|balance|saldo)(?: (?:\d+|(?:of|for|per) .*|eur|euros?|usd|gbp|costs?|amount|expenses|income|spent|price|due))*$", wakeword.words(label)))


def span(days):
    if not 0 <= days < 1_000_000:
        return f"{days:.15g}"
    seconds = round(days * 86400)
    return f"{seconds // 3600}:{seconds // 60 % 60:02}" + (f":{seconds % 60:02}" if seconds % 60 else "")


def day(number, is_1904):
    """Excel counts days from the end of 1899, or from 1904."""
    if not 0 <= number < 2_950_000:
        return f"{number:.15g}"
    minutes = round(number * 1440)
    then = datetime.datetime(1904, 1, 1) if is_1904 else datetime.datetime(1899, 12, 30)
    return (then + datetime.timedelta(minutes=minutes)).strftime("%H:%M" if number < 1 else "%Y-%m-%d" if minutes % 1440 == 0 else "%Y-%m-%d %H:%M")


# Two of them

def lines(text):
    return [line for line in (" ".join(line.split()) for line in text.splitlines()) if line]


def compare(old, new):
    """What was added, removed and changed from one text to another, by lines. Without an AI. Changed holds pairs of the old one and the new one."""
    added, removed, changed, words = [], [], [], lambda line: set(wakeword.words(line).split())
    for what, a, b, c, d in difflib.SequenceMatcher(None, old, new, autojunk=False).get_opcodes():
        if what == "equal":
            continue
        # shortcut: it looks 40 lines ahead, or two long texts would take a minute. Search by rare words if moved lines matter.
        after, ahead = new[c:d], [words(line) for line in new[c:d]]
        for line in old[a:b]:  # the one that took its place, if most of its words are still there
            own = words(line)
            at = next((i for i, other in enumerate(ahead[:40]) if _is_alike(own, other)), None)
            if at is None:
                removed.append(line)
                continue
            added += after[:at]
            changed.append([line, after[at]])
            del after[:at + 1], ahead[:at + 1]
        added += after
    return added, removed, changed


def _is_alike(a, b):
    return len(a & b) * 2 >= max(len(a), len(b), 1)


def check_shared(file):
    import io, json, tempfile
    from pathlib import Path
    cases = json.loads(file.read_text(encoding="utf-8"))["files"]

    def pack(parts):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w", zipfile.ZIP_DEFLATED) as made:
            for name, words in parts.items():
                made.writestr(name, words)
        return data.getvalue()
    with tempfile.TemporaryDirectory() as folder:
        def make(name, data):
            Path(folder, name).write_bytes(data)
            return os.path.join(folder, name)

        def trouble(path):
            try:
                return "read: " + read(path).text[:80]
            except Trouble as problem:
                return str(problem)
        for one in cases["read"]:
            found = read(make(one["name"], pack(one["parts"])))
            assert found == Found(one["text"], False, one["sums"]), found
        for one in cases["refused"]:
            assert trouble(make(one["name"], pack(one["parts"]))) == one["why"], one["name"]
        good, word = pack(cases["read"][0]["parts"]), "word/document.xml"
        for cut in (0, 1, 30, len(good) // 2, len(good) - 1):
            assert trouble(make("cut.docx", good[:cut])) == _DAMAGED, cut
        for at in range(0, len(good), 7):  # whatever is in it, it must end
            trouble(make("bad.docx", good[:at] + bytes([good[at] ^ 0xFF]) + good[at + 1:]))
        huge = pack({word: bytes(70_000_000)})
        assert len(huge) < 1_000_000 and trouble(make("bomb.docx", huge)) == "it unpacks to far too much"
        assert trouble(make("liar.docx", huge.replace(struct.pack("<I", 70_000_000), struct.pack("<I", 1000)))) == _DAMAGED
        wide = dict(cases["read"][1]["parts"], **{"xl/worksheets/sheet1.xml": "<worksheet><sheetData><row>" + '<c r="ZZZ1"/>' * 1_000_000 + "</row></sheetData></worksheet>"})
        found = read(make("wide.xlsx", pack(wide)), 20_000)
        assert found.is_cut and len(found.text) <= 20_000 and not found.sums
        assert trouble(make("binary.txt", b"A\0B")) == "it isn't text" and trouble(os.path.join(folder, "none.txt")) == "it isn't there" and "PDF" in trouble(make("a.pdf", b"%PDF-1.4")) and not can_read("a.pdf")
        os.mkdir(os.path.join(folder, "folder.txt"))
        assert trouble(os.path.join(folder, "folder.txt")) == "it isn't an ordinary file"
        if hasattr(os, "mkfifo"):
            os.mkfifo(os.path.join(folder, "pipe.txt"))
            os.symlink("/etc/hosts", os.path.join(folder, "link.txt"))
            assert trouble(os.path.join(folder, "pipe.txt")) == "it isn't an ordinary file" and trouble(os.path.join(folder, "link.txt")) == "I'm not allowed to open it"
        long = read(make("huge.csv", "ä,1\n".encode() * 1_000_000), 1000)
        assert long.is_cut and len(long.text) == 1000 and long.text.startswith("ä,1\n")
        assert read(make("old.txt", b"caf\xe9")).text == "café" and read(make("wide.txt", "né".encode("utf-16"))).text == "né"
    assert column("C7") == 2 and column("AB1") == 27 and letters(27) == "AB" and day(1.5, True) == "1904-01-02 12:00"
    started = time.monotonic()
    assert len(compare([f"alpha{i} beta{i}" for i in range(3000)], [f"gamma{i} delta{i}" for i in range(3000)])[0]) == 3000 and time.monotonic() - started < 10
    for one in cases["compared"]:
        found = compare(lines(one["old"]), lines(one["new"]))
        assert found == (one["added"], one["removed"], one["changed"]), found
        assert compare(lines(one["old"]), lines(one["old"])) == ([], [], [])
