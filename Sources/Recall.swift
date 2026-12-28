import Foundation

/// Finds the notes whose words fit a request, with the search that SQLite brings along. The index is only ever in memory, so nothing private gets onto the disk.
enum Recall {
    private static var indexed: (database: ObjectIdentifier, notes: [Note])?
    private static let small = Set("""
        a about after again all also am an and any are as at be because been before but by can could d did do does doing done don down for from get give go had has have he hello help her here hers hey hi him his how i if in into is it its just know let like ll look make may me more most much my need new no not now of off ok okay on one only or our out over please put re s say see she should so some still sure t take tell than thank thanks that the their them then there these they thing think this those to today too up us use ve very want was way we well went were what when where which while who whose why will with would yes yet you your
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func terms(_ words: String) -> [String] {
        var seen = Set<String>()
        return WakeWord.words(words).split(separator: " ").map(String.init).filter { $0.count > 1 && !small.contains($0) && seen.insert($0).inserted }.prefix(24).map { $0 }
    }

    /// The best first. What has faded counts less, but is still found if nothing else fits.
    static func search(_ words: String, among notes: [Note], in database: Database, strength: (Note) -> Double) throws -> [Note] {
        let terms = terms(words)
        if terms.isEmpty || notes.isEmpty { return [] }
        if indexed?.database != ObjectIdentifier(database) || indexed?.notes != notes {
            try database.run("pragma temp_store = memory")
            try database.run("create virtual table if not exists temp.words using fts5(key unindexed, name, also, facts, tokenize = 'porter unicode61 remove_diacritics 2')")
            try database.together(isReading: true) {
                try database.run("delete from temp.words")
                for note in notes { try database.run("insert into temp.words values (?, ?, ?, ?)", note.key, note.name + " " + note.project, note.also.joined(separator: " "), note.facts) }
            }
            indexed = (ObjectIdentifier(database), notes)
        }
        let known = Dictionary(notes.map { ($0.key ?? "", $0) }) { first, _ in first }
        let found = try database.run("select key, bm25(words, 0, 6, 5, 1) from temp.words where words match ? order by 2 limit 20", terms.map { "\"\($0)\"" }.joined(separator: " OR "))
            .compactMap { row in (row[0] as? String).flatMap { known[$0] }.map { ($0, -(row[1] as? Double ?? 0) * (0.5 + strength($0) / 2)) } }
            .sorted { $0.1 > $1.1 }
        return found.filter { $0.1 >= (found.first?.1 ?? 0) * 0.35 }.map(\.0)
    }
}

/// Keeps the notes in order without an AI and without losing anything: what is replaced stays in the note's past.
enum Tidy {
    /// As they are compared: without plurals, and "doesn't" like "don't".
    static func words(_ text: String) -> [String] {
        WakeWord.words(text).split(separator: " ").map { $0 == "doesn" ? "don" : $0.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : String($0) }
    }
    static let not: Set = ["not", "no", "never", "t", "dont", "cannot", "without", "nothing", "nobody", "none", "neither", "nor"] // a "not" that is gone turns it around

    static func sentences(_ facts: String) -> [String] {
        facts.replacing(#/(?<end>[.!?])\s+/#, with: { $0.end + "\n" }).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Whether the facts say exactly that already. A longer sentence may mean something else: "her son is allergic to nuts".
    static func isKnown(_ new: String, in facts: String) -> Bool {
        func bare(_ text: String) -> String { text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".!? ")) }
        let old = Set((sentences(facts) + facts.split(separator: "\n").map(String.init)).map(bare))
        return sentences(new).allSatisfy { old.contains(bare($0)) }
    }

    /// What can only have one value at a time, such as where someone lives, and that value.
    private struct Single { let subject, value, whose: String }
    // The same as in windows/recall.py.
    private static let hasOne = #/^(?:(?:the )?user (?:s )?|he |she |it |they |i )?(?:(?:now |currently )?(?<verb>live in|live at|work at|work for|weigh|cost|is called|is named) (?!an? )|(?:(?:his|her|their|the|its|my) )?(?<thing>(?:\w+ ){0,2}?(?:phone|number|mobile|email|address|addres|birthday|age|boss|bos|salary|height|weight|size|deadline|price|version)) is )(?<value>.+)$/#
    private static let isAged = #/^(?:(?:the )?user |he |she |it |they )?(?:is|turned) (\d+)(?: year old)?$/#
    private static func single(_ sentence: String) -> Single? {
        let all = words(sentence), text = all.joined(separator: " ")
        let whose = all.lazy.compactMap { ["his": "he", "he": "he", "her": "she", "she": "she"][$0] }.first ?? ""
        if let found = text.firstMatch(of: hasOne) { return Single(subject: String(found.verb ?? found.thing ?? ""), value: " \(found.value) ", whose: whose) }
        return text.firstMatch(of: isAged).map { Single(subject: "age", value: " \($0.1) ", whose: whose) }
    }
    private static func clash(_ a: Single, _ b: Single) -> Bool {
        a.subject == b.subject && (a.whose == b.whose || a.whose.isEmpty || b.whose.isEmpty) && !a.value.contains(b.value) && !b.value.contains(a.value)
    }
    /// Sentences in one note that can't both be true, the older one first.
    static func clashes(_ facts: String) -> [(old: String, new: String)] {
        // shortcut: only the last 200 sentences, because every pair is compared.
        let all = sentences(facts).suffix(200).compactMap { line in single(line).map { (line, $0) } }
        return all.indices.flatMap { i in all[(i + 1)...].filter { clash(all[i].1, $0.1) }.map { (all[i].0, $0.0) } }
    }
    /// Whether the user corrects something. "I also work at Tesco" doesn't.
    static func corrects(_ heard: String) -> Bool {
        heard.contains(#/\b(?:now|actually|moved|no longer|any ?more|changed?|instead|correct(?:ion)?|wrong|new|not)\b/#.ignoresCase()) && !heard.contains(#/\b(?:also|other|another|second|too|both|as well)\b/#.ignoresCase())
    }
    /// The facts without what the new ones correct.
    static func without(_ facts: String, contradictedBy new: String) -> String {
        let new = sentences(new).compactMap(single)
        return facts.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            let old = sentences(String(line)), kept = old.filter { old in single(old).map { old in !new.contains { clash(old, $0) } } ?? true }
            return kept.count == old.count ? String(line) : kept.isEmpty ? nil : kept.joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// "the dog" is "my dog". Empty if a name has more than plain words, because "C" isn't "C++".
    static func plain(_ name: String) -> String {
        guard name.allSatisfy({ $0.isLetter || $0.isNumber || " '’-_.".contains($0) }) else { return "" }
        return words(name).filter { !["a", "an", "the", "my", "our"].contains($0) }.joined(separator: " ")
    }
    /// Notes that seem to be about the same thing.
    static func twins(of note: Note, among notes: [Note]) -> [Note] {
        let names = Set(([note.name] + note.also).map(plain)).subtracting([""])
        return notes.filter { $0.key != note.key && $0.isPrivate == note.isPrivate && !names.isDisjoint(with: ([$0.name] + $0.also).map(plain)) }
    }

    /// Health, money, papers and the like, which should not be sent around. Better one too many: the user can change it.
    static func isSensitive(_ text: String) -> Bool {
        if Redact.hide(text) != text { return true }
        // The same as in windows/recall.py. Both have to pass "private" in tests/recall.json.
        return text.contains(#/\b(?:diagnos\w+|medications?|prescri\w+|antidepressants?|therap(?:y|ist)|psychiatr\w+|depress(?:ion|ed)|anxiety|bipolar|adhd|autis\w+|cancer|tumou?r|hiv|aids|std|diabet\w+|epilep\w+|pregnan\w+|miscarriage|abortion|surgery|disabilit\w+|rehab|addict\w+|alcoholi\w+|suicid\w+|salary|earns?|income|net worth|in debt|debts?|loans?|mortgage|bankrupt\w*|iban|sort code|account number|credit score|tax id|passport number|social security|ssn|national insurance|driving licen[cs]e number|divorc\w+|affair|custody|arrested|convict\w+|criminal record|sexual\w*|gay|lesbian|bisexual|transgender|undocumented|asylum)\b|\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,}/#.ignoresCase())
    }
    /// Whether the user asked for it.
    static func wantsPrivate(_ heard: String) -> Bool {
        heard.contains(#/\b(?:privately|private note|confidential(?:ly)?|between (?:us|you and me)|to yourself|(?:don['’]?t|do not|never) tell (?:anyone|anybody|others)|(?:keep|this|that|it)(?:['’]s| is| this| that| it)? (?:private|secret))\b/#.ignoresCase())
    }
}
