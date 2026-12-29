import Compression
import Foundation
import PDFKit

/// The text of a document, read on this Mac. A file can come from anybody: everything about it has a limit, nothing is fetched for it, and nothing in it runs.
enum Reader {
    struct Trouble: Error, Equatable { let text: String } // follows "I can't read it: "
    struct Found: Equatable { var text: String, isCut = false, sums: [String] = [] } // the sums of the columns of a table
    static let kinds: Set = ["txt", "text", "md", "markdown", "csv", "tsv", "docx", "xlsx", "pdf"]
    static let largest = 50_000_000 // bytes. Of plain text, only the beginning is read
    static let unpacked = 60_000_000 // bytes that one file may turn into
    private static let isDamaged = Trouble(text: "it is damaged")

    static func canRead(_ path: String) -> Bool { kinds.contains((path as NSString).pathExtension.lowercased()) }

    /// `most` is in letters.
    static func read(_ path: String, most: Int = 200_000) throws -> Found {
        let kind = (path as NSString).pathExtension.lowercased(), isPlain = !["docx", "xlsx", "pdf"].contains(kind)
        guard kinds.contains(kind) else { throw Trouble(text: "I don't know that kind of file") }
        let handle = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) // a pipe would wait for ever
        guard handle >= 0 else { throw Trouble(text: errno == ENOENT ? "it isn't there" : "I'm not allowed to open it") }
        let file = FileHandle(fileDescriptor: handle, closeOnDealloc: true)
        var about = stat()
        guard fstat(handle, &about) == 0, about.st_mode & S_IFMT == S_IFREG else { throw Trouble(text: "it isn't an ordinary file") }
        if about.st_flags & isAway != 0 { throw Trouble(text: "it is only in the cloud so far") }
        if !isPlain, about.st_size > largest { throw Trouble(text: "it is too large") }
        guard let data = try? file.read(upToCount: isPlain ? most * 4 : largest) ?? Data() else { throw Trouble(text: "I'm not allowed to open it") }
        var found = switch kind {
        case "pdf": try pdf(data, most)
        case "docx": try docx(Zip(data), most)
        case "xlsx": try xlsx(Zip(data), most)
        default: Found(text: try plain(data, about.st_size > data.count), isCut: about.st_size > data.count)
        }
        if found.text.count > most { (found.text, found.isCut) = (String(found.text.prefix(most)), true) }
        return found
    }
    static let isAway: UInt32 = 0x4000_0000 // SF_DATALESS: opening it would download it

    private static func plain(_ data: Data, _ isCut: Bool) throws -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data.count % 2 == 0 ? data : data.dropLast(), encoding: .utf16) ?? "" }
        if data.prefix(10_000).contains(0) { throw Trouble(text: "it isn't text") }
        // Cut in the middle of a letter.
        for cut in 0..<(isCut ? 4 : 1) { if let text = String(data: data.dropLast(cut), encoding: .utf8) { return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text } }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func pdf(_ data: Data, _ most: Int) throws -> Found {
        guard let document = PDFDocument(data: data) else { throw isDamaged }
        if document.isLocked { throw Trouble(text: "it needs a password") }
        let limit = Date() + 20
        var text = "", size = 0
        for i in 0..<document.pageCount {
            guard size <= most, Date() < limit else { return Found(text: text, isCut: true) }
            autoreleasepool {
                let page = document.page(at: i)?.string ?? ""
                size += page.count
                text += page + "\n"
            }
        }
        if !text.contains(where: \.isLetter) { throw Trouble(text: "it holds only pictures") }
        return Found(text: text)
    }

    // MARK: Word

    private static func docx(_ zip: Zip, _ most: Int) throws -> Found {
        guard let name = ["word/document.xml"].first(where: zip.has) ?? zip.names.sorted().first(where: { $0.contains(#/^word\/document\d*\.xml$/#) }) else { throw isDamaged }
        var text = "", size = 0, isText = false, cells = 0, skipped = 0, isCut = false
        func add(_ more: String) { text += more; size += more.utf8.count }
        try Xml.parse(zip.part(name)) { tag, _ in
            switch tag {
            case "Fallback": skipped += 1 // the same once more, for old programs
            case "t": isText = true
            case "tab": add("\t")
            case "br", "cr": add("\n")
            case "tc": cells += 1
            default: break
            }
            isCut = size > most * 4
            return !isCut
        } text: { if isText, skipped == 0 { add($0) } } end: { tag in
            switch tag {
            case "Fallback": skipped -= 1
            case "t": isText = false
            case "p": add(cells > 0 ? " " : "\n")
            case "tc": cells -= 1; add("\t")
            case "tr": add("\n")
            default: break
            }
        }
        return Found(text: text, isCut: isCut)
    }

    // MARK: Excel

    private static func xlsx(_ zip: Zip, _ most: Int) throws -> Found {
        var sheets: [(name: String, id: String)] = [], targets: [String: String] = [:], shared: [String] = [], formats: [String: String] = [:], styles: [Look] = [], is1904 = false, isCut = false
        try Xml.parse(zip.part("xl/workbook.xml")) { tag, about in
            if tag == "sheet", sheets.count < 100 { sheets.append((about["name"] ?? "", about.first { $0.key.hasSuffix(":id") }?.value ?? "")) }
            if tag == "workbookPr" { is1904 = ["1", "true"].contains(about["date1904"] ?? "") }
            return true
        }
        try Xml.parse(zip.part("xl/_rels/workbook.xml.rels")) { tag, about in
            if tag == "Relationship", targets.count < 10_000, let id = about["Id"], let target = about["Target"] { targets[id] = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target }
            return true
        }
        if zip.has("xl/sharedStrings.xml") {
            var one = "", isText = false, hidden = 0
            try Xml.parse(zip.part("xl/sharedStrings.xml")) { tag, _ in
                if shared.count >= mostShared { isCut = true; return false }
                if tag == "si" { one = "" }
                if tag == "rPh" { hidden += 1 }
                isText = tag == "t" && hidden == 0
                return true
            } text: { if isText { one += $0 } } end: { tag in
                if tag == "si" { shared.append(one) }
                if tag == "rPh" { hidden -= 1 }
                isText = false
            }
        }
        if zip.has("xl/styles.xml") {
            var isUsed = false
            try Xml.parse(zip.part("xl/styles.xml")) { tag, about in
                if tag == "numFmt", let id = about["numFmtId"] { formats[id] = about["formatCode"] ?? "" }
                if tag == "cellXfs" { isUsed = true }
                if tag == "xf", isUsed, styles.count < 100_000 { styles.append(look(about["numFmtId"] ?? "", formats)) }
                return true
            } end: { if $0 == "cellXfs" { isUsed = false } }
        }
        var text = "", size = 0, sums: [String] = []
        for sheet in sheets {
            guard let name = targets[sheet.id], zip.has(name) else { continue }
            if size > most * 4 { isCut = true; break }
            text += (text.isEmpty ? "" : "\n") + "Sheet: \(sheet.name)\n"
            var row: [String] = [], column = 0, kind = "", look = Look.number, numbers: [(column: Int, value: Double)] = [], label = "", words = 0, hasNumbers = false, hasTitles = false, unclear: Set<Int> = [], value = "", isValue = false
            var wasCut = false, titles: [Int: String] = [:], totals: [Int: (sum: Double, count: Int)] = [:]
            try Xml.parse(zip.part(name)) { tag, about in
                switch tag {
                case "row": (row, numbers, label, words) = ([], [], "", 0)
                case "c":
                    column = min(about["r"].map(Self.column) ?? row.count, row.count + 50) // one far to the right must not cost much
                    (kind, value) = (about["t"] ?? "n", "")
                    look = about["s"].flatMap(Int.init).flatMap { styles.indices.contains($0) ? styles[$0] : nil } ?? .number
                case "v", "t": isValue = true
                default: break
                }
                wasCut = size > most * 4
                return !wasCut
            } text: { if isValue { value += $0 } } end: { tag in
                switch tag {
                case "v", "t": isValue = false
                case "c":
                    if kind == "s" { value = Int(value).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? "" }
                    else if kind == "b" { value = value == "1" ? "yes" : "no" }
                    else if kind == "n", let number = Double(value), number.isFinite {
                        switch look {
                        case .day: value = day(number, is1904)
                        case .span: value = span(number)
                        case .number:
                            value = String(format: "%.15g", number)
                            numbers.append((column, number))
                        }
                    }
                    if kind != "n", !value.isEmpty, titles[column] == nil { titles[column] = value }
                    if kind != "n", !value.isEmpty { (label, words) = (label.isEmpty ? value : label, words + 1) }
                    size += column - row.count + value.utf8.count + 1 // already here, because one row alone can be without end
                    while row.count < column { row.append("") }
                    row.append(value.split(whereSeparator: \.isNewline).joined(separator: " "))
                case "row":
                    // Years above the columns are their names, and a row with a total is not counted again.
                    if !hasNumbers, !hasTitles, !numbers.isEmpty, numbers.allSatisfy({ (1900...2100).contains($0.value) && $0.value == $0.value.rounded() }) {
                        let areInOrder = numbers.count > 1 && Swift.zip(numbers, numbers.dropFirst()).allSatisfy { abs($0.value - $1.value) == 1 }
                        for one in numbers { if areInOrder { titles[one.column] = String(Int(one.value)) } else { unclear.insert(one.column) } } // a year, or an amount?
                    } else if !isTotal(label) {
                        for one in numbers {
                            totals[one.column, default: (0, 0)].sum += one.value
                            totals[one.column]!.count += 1
                        }
                    }
                    (hasNumbers, hasTitles) = (hasNumbers || !numbers.isEmpty, hasTitles || words > 1)
                    text += row.joined(separator: "\t") + "\n"
                    size += 1
                default: break
                }
            }
            if wasCut { (text, isCut) = (text + row.joined(separator: "\t"), true) } else { // of a part, a sum would be wrong
                sums += totals.filter { !unclear.contains($0.key) && $0.value.count > 1 && $0.value.sum.isFinite }.sorted { $0.key < $1.key }.prefix(30).map { "\(sheet.name), column \(letters($0.key))\(titles[$0.key].map { " “\($0.prefix(60))”" } ?? ""): \(String(format: "%.15g", ($0.value.sum * 1e6).rounded() / 1e6)) from \($0.value.count) numbers" }
            }
        }
        return Found(text: text, isCut: isCut, sums: sums)
    }
    /// "C7" gives 2.
    static func column(_ place: String) -> Int { place.uppercased().unicodeScalars.prefix { ("A"..."Z").contains($0) }.prefix(3).reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1 }
    static func letters(_ column: Int) -> String { (column >= 26 ? letters(column / 26 - 1) : "") + String(UnicodeScalar(UInt8(65 + column % 26))) }
    enum Look { case number, day, span }
    /// What a number stands for, by its format. `[h]:mm` counts hours, also more than a day.
    static func look(_ id: String, _ formats: [String: String]) -> Look {
        guard let format = formats[id] else { return id == "46" ? .span : Int(id).map { (14...22).contains($0) || [45, 47].contains($0) } == true ? .day : .number }
        if format.contains(#/\[(?:h+|m+|s+)\]/#.ignoresCase()) { return .span }
        let signs = format.lowercased().replacing(#/"[^"]*"|\[[^\]]*\]|\\./#, with: "")
        return signs.contains(#/[dmyhs]/#) && !signs.contains(#/[cfi-lnoqrt-xz]/#) ? .day : .number // "Standard" is not a date
    }
    static func isTotal(_ label: String) -> Bool { WakeWord.words(label).contains(#/^(?:(?:grand|sub|net|overall|running|final|total) ?)*(?:totals?|subtotals?|sum|gesamt|gesamtsumme|gesamtbetrag|summe|zwischensumme|somme|suma|totale|totaal|balance|saldo)(?: (?:\d+|(?:of|for|per) .*|eur|euros?|usd|gbp|costs?|amount|expenses|income|spent|price|due))*$/#) }
    static func span(_ days: Double) -> String {
        guard days >= 0, days < 1_000_000 else { return String(format: "%.15g", days) }
        let seconds = Int((days * 86400).rounded()), end = seconds % 60 == 0 ? "" : String(format: ":%02d", seconds % 60)
        return "\(seconds / 3600):" + String(format: "%02d", seconds / 60 % 60) + end
    }
    /// Excel counts days from the end of 1899, or from 1904.
    static func day(_ number: Double, _ is1904: Bool) -> String {
        guard number >= 0, number < 2_958_466 else { return String(format: "%.15g", number) }
        let form = DateFormatter(), minutes = (number * 1440).rounded()
        (form.locale, form.timeZone) = (Locale(identifier: "en_US_POSIX"), .gmt)
        form.dateFormat = number < 1 ? "HH:mm" : minutes.truncatingRemainder(dividingBy: 1440) == 0 ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm"
        return form.string(from: Date(timeIntervalSince1970: minutes * 60 - (is1904 ? 24107 : 25569) * 86400))
    }

    // MARK: The parts

    /// Only what is needed to read a document: its parts, each with a limit on what it may turn into.
    final class Zip {
        private var parts: [String: (method: Int, packed: Int, size: Int, at: Int)] = [:]
        private let data: [UInt8]
        private var room = Reader.unpacked
        private(set) var isOdd = false // it holds a link, or a name twice
        var names: [String] { Array(parts.keys) }
        func has(_ name: String) -> Bool { parts[name] != nil }

        private func number(_ at: Int, _ length: Int) throws -> Int {
            guard at >= 0, at + length <= data.count else { throw isDamaged }
            return (0..<length).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) }
        }
        init(_ data: Data) throws {
            self.data = [UInt8](data)
            // The list of parts is at the end, before a comment of up to 64 KB.
            var end = self.data.count - 22
            while try end >= 0 && number(end, 4) != 0x0605_4B50 { end -= 1; if end < self.data.count - 65_600 { throw isDamaged } }
            guard end >= 0 else { throw isDamaged }
            var at = try number(end + 16, 4)
            for _ in 0..<(try number(end + 10, 2)) {
                guard try number(at, 4) == 0x0201_4B50 else { throw isDamaged }
                let length = try number(at + 28, 2), flags = try number(at + 8, 2)
                _ = try number(at + 46, length)
                if flags & 1 != 0 { throw Trouble(text: "it needs a password") }
                let name = String(decoding: self.data[(at + 46)..<(at + 46 + length)], as: UTF8.self)
                if try parts[name] != nil || number(at + 38, 4) >> 28 == 0xA { isOdd = true }
                parts[name] = (try number(at + 10, 2), try number(at + 20, 4), try number(at + 24, 4), try number(at + 42, 4))
                at += 46 + length + (try number(at + 30, 2)) + (try number(at + 32, 2))
            }
        }
        func part(_ name: String) throws -> Data {
            guard let part = parts[name] else { throw isDamaged }
            guard part.size <= room else { throw Trouble(text: "it unpacks to far too much") }
            guard try number(part.at, 4) == 0x0403_4B50 else { throw isDamaged }
            let start = part.at + 30 + (try number(part.at + 26, 2)) + (try number(part.at + 28, 2))
            guard start + part.packed <= data.count else { throw isDamaged }
            room -= part.size
            if part.method == 0 { return Data(data[start..<(start + part.packed)]) }
            guard part.method == 8 else { throw isDamaged }
            // One byte more than it says it has: then it doesn't tell the truth.
            var new = Data(count: part.size + 1)
            let count = new.withUnsafeMutableBytes { new in
                data.withUnsafeBufferPointer { compression_decode_buffer(new.baseAddress!.assumingMemoryBound(to: UInt8.self), part.size + 1, $0.baseAddress! + start, part.packed, nil, COMPRESSION_ZLIB) }
            }
            guard count == part.size else { throw isDamaged }
            return new.dropLast()
        }
    }

    /// Goes through XML. One that defines words of its own is refused: no document needs that, and it can grow without end or point to other files.
    final class Xml: NSObject, XMLParserDelegate {
        private let start: (String, [String: String]) -> Bool, text: (String) -> Void, end: (String) -> Void
        private var isHostile = false, wasStopped = false
        private init(_ start: @escaping (String, [String: String]) -> Bool, _ text: @escaping (String) -> Void, _ end: @escaping (String) -> Void) { (self.start, self.text, self.end) = (start, text, end) }

        /// `start` returns false when it has enough.
        static func parse(_ data: Data, start: (String, [String: String]) -> Bool, text: (String) -> Void = { _ in }, end: (String) -> Void = { _ in }) throws {
            if data.range(of: Data("<!DOCTYPE".utf8)) != nil || data.range(of: Data("<!ENTITY".utf8)) != nil { throw isDamaged }
            try withoutActuallyEscaping(start) { start in try withoutActuallyEscaping(text) { text in try withoutActuallyEscaping(end) { end in
                let reader = Xml(start, text, end), parser = XMLParser(data: data)
                (parser.delegate, parser.shouldProcessNamespaces, parser.shouldResolveExternalEntities, parser.externalEntityResolvingPolicy) = (reader, true, false, .never)
                let isWhole = parser.parse()
                parser.delegate = nil
                if reader.isHostile || !isWhole && !reader.wasStopped { throw isDamaged }
            } } }
        }
        func parser(_ parser: XMLParser, didStartElement tag: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            if !wasStopped, !start(tag, attributes) { wasStopped = true; parser.abortParsing() }
        }
        func parser(_ parser: XMLParser, didEndElement tag: String, namespaceURI: String?, qualifiedName: String?) { if !wasStopped { end(tag) } }
        func parser(_ parser: XMLParser, foundCharacters text: String) { if !wasStopped { self.text(text) } }
        // Also in another alphabet, where the look at the bytes finds nothing.
        func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) { isHostile = true; parser.abortParsing() }
        func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) { isHostile = true; parser.abortParsing() }
    }

    // MARK: Two of them

    /// What was added, removed and changed from one text to another, by lines. Without an AI.
    struct Differences: Equatable {
        var added: [String] = [], removed: [String] = [], changed: [[String]] = [] // the old one and the new one
        var isEmpty: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty }
    }
    private static let mostShared = 1_000_000 // texts of a table
    static let mostLines = 3000 // of each
    static func lines(_ text: String) -> [String] { text.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty } }

    static func compare(_ old: [String], _ new: [String]) -> Differences {
        var gone = Set<Int>(), came = Set<Int>(), found = Differences(), i = 0, j = 0
        for change in new.difference(from: old) {
            switch change {
            case .remove(let at, _, _): gone.insert(at)
            case .insert(let at, _, _): came.insert(at)
            }
        }
        func words(_ line: String) -> Set<Substring> { Set(WakeWord.words(line).split(separator: " ")) }
        while i < old.count || j < new.count {
            var before: [String] = [], after: [String] = []
            while gone.contains(i) || came.contains(j) {
                if gone.contains(i) { before.append(old[i]); i += 1 } else { after.append(new[j]); j += 1 }
            }
            // shortcut: it looks 40 lines ahead, or two long texts would take a minute. Search by rare words if moved lines matter.
            var ahead = after.map(words)[...]
            for line in before { // the one that took its place, if most of its words are still there
                let own = words(line)
                if let at = ahead.prefix(40).firstIndex(where: { isAlike(own, $0) }).map({ $0 - ahead.startIndex }) {
                    found.added += after[..<at]
                    found.changed.append([line, after[at]])
                    after.removeSubrange(...at)
                    ahead = ahead.dropFirst(at + 1)
                } else { found.removed.append(line) }
            }
            found.added += after
            (i, j) = (i + 1, j + 1)
        }
        return found
    }
    private static func isAlike(_ a: Set<Substring>, _ b: Set<Substring>) -> Bool {
        a.intersection(b).count * 2 >= max(a.count, b.count, 1)
    }
}
