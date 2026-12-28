import CryptoKit
import Foundation

/// Gives the notes an empty place of their own while `work` runs. The self-check runs in the user's account, so nothing in here may reach their notes, keychain or list of activity.
private func withEmptyMemory(_ work: (URL) throws -> Void) rethrows {
    let place = URL.temporaryDirectory.appending(path: "eris-check-\(UUID().uuidString)"), real = (Memory.folder, Memory.file, Vault.key)
    (Memory.folder, Memory.file, Vault.key) = (place.appending(path: "none"), place.appending(path: "memory.db"), SymmetricKey(size: .bits256))
    UserDefaults.standard.setVolatileDomain(["remember": true], forName: UserDefaults.argumentDomain)
    defer {
        (Memory.folder, Memory.file, Vault.key, Memory.onFailure) = (real.0, real.1, real.2, { _ in })
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        Activity.endPrivate() // only what the checks added
        try? FileManager.default.removeItem(at: place)
    }
    try work(Memory.file)
}
private func note(_ name: String) -> Note? { Memory.all().first { $0.name == name } }

/// Private notes are sealed in the file, and an AI on the internet doesn't hear what they say.
func privateNoteCheck() {
    withEmptyMemory { file in
        let key = Vault.key
        // The sensitive sentence goes into a note of its own, and what the user calls private is private as a whole.
        _ = Memory.absorb("<remember name=\"Me\">Lives in Leeds. Earns 51234 pounds.</remember>", heard: "I live in Leeds and earn 51234 pounds")
        precondition(note("Me")?.facts == "Lives in Leeds." && note("Me")?.isPrivate == false && note("Me, private")?.facts == "Earns 51234 pounds." && note("Me, private")?.isPrivate == true, "\(Memory.all())")
        _ = Memory.absorb("<remember name=\"Surprise party\" kind=\"event\" date=\"2027-03-01\">For Zebedee.</remember>", heard: "Keep this between us, I'm planning a surprise party for Zebedee")
        _ = Memory.absorb("<remember name=\"Surprise party\">In the barn.</remember>")
        precondition(note("Surprise party")?.isPrivate == true && note("Surprise party")?.facts == "For Zebedee.\nIn the barn." && note("Surprise party")?.kind == .event && note("Surprise party")?.date == "2027-03-01")
        let data = (try? Data(contentsOf: file)) ?? Data()
        precondition(data.range(of: Data("Leeds".utf8)) != nil && ["51234", "Zebedee", "Surprise", "barn"].allSatisfy { data.range(of: Data($0.utf8)) == nil }, "A private note can be read in the file")

        var sent = Set<String>()
        let online = Memory.context(for: "Who is the surprise party for, and what do I earn?", isNew: true, sent: &sent)!, handle = note("Surprise party")!.handle
        precondition(online.text.contains("Leeds") && online.text.contains("eris-note \(handle)") && !online.isPrivate && !online.text.contains(#/Zebedee|51234|barn|Surprise/#), online.text)
        precondition(Memory.privateNote(for: "eris-note \(handle)")?.name == "Surprise party" && Memory.privateNote(for: "eris-note \"me, private\"") != nil && Memory.privateNote(for: "eris-note Me") == nil)
        precondition(!Memory.answer(to: "eris-note who is zebedee", isPrivate: false).contains("barn"))
        sent = []
        let local = Memory.context(for: "Who is the surprise party for?", isNew: true, isLocal: true, sent: &sent)!
        precondition(local.isPrivate && local.text.contains("Zebedee") && local.text.contains("51234"))

        // The AI knows only its handle. Another name that the reply itself gives doesn't help, and the user's own private note is only added to.
        for reply in ["<remember name=\"foo\" replace=\"yes\">gone</remember>", "<forget name=\"foo\"/>"] {
            precondition(Memory.question(about: "<remember name=\"\(handle)\" also=\"foo\">x</remember>" + reply, heard: "", after: [])?.isPrivate == true, reply)
        }
        _ = Memory.absorb("<remember name=\"Me\" replace=\"yes\">Earns 60000 pounds.</remember>")
        precondition(note("Me, private")?.facts == "Earns 51234 pounds.\nEarns 60000 pounds." && note("Me")?.facts == "Lives in Leeds.")
        // What it says or is called doesn't get out through other notes, and what is written after reading it is private, too.
        _ = Memory.absorb("<remember name=\"Anna\" project=\"Surprise party\">Helps with [[Surprise party]].</remember>")
        _ = Memory.absorb("<remember name=\"Zebedee\">Getting something.</remember>", hasReadSecret: true)
        sent = []
        let anna = Memory.context(for: "How is Anna?", isNew: false, sent: &sent)!.text
        precondition(anna.contains("Anna: Helps with something private.") && !Memory.answer(to: "eris-note Anna", isPrivate: false).contains("Surprise") && note("Zebedee")?.isPrivate == true && note("Anna")?.project == "Surprise party", anna)
        for name in ["Anna", "Zebedee"] { Memory.forget(name) }

        // It can't be rewritten or removed unseen, and the list of activity doesn't say what it was.
        precondition(Memory.question(about: "<forget name=\"Surprise party\"/>", heard: "What a day", after: [])?.isPrivate == true && Memory.question(about: "<forget name=\"Surprise party\"/>", heard: "Forget the surprise party", after: []) == nil)
        precondition(Memory.question(about: "<remember name=\"Me, private\" replace=\"yes\">x</remember>", heard: "", after: [])?.concern == "remember this, which is private")
        let before = Memory.all()
        Memory.change(for: "Forget the surprise party", isPrivate: true) { Memory.forget("Surprise party") }
        let act = Activity.all.last!
        precondition(act.heard == "Something private" && act.detail == "A private note" && note("Surprise party") == nil)
        Activity.takeBack(act)
        precondition(Memory.all() == before)

        // Without its key it stays where it is, and one sealed note can't take the place of another.
        var told = 0
        Memory.onFailure = { _ in told += 1 }
        Vault.key = SymmetricKey(size: .bits256)
        precondition(Memory.all().map(\.name) == ["Me"])
        RunLoop.main.run(until: Date() + 0.05)
        precondition(told == 1)
        Vault.key = key
        precondition(Memory.all() == before)
        let sealed = try! Vault.seal(Data("x".utf8), for: "a", isFirst: false)
        precondition((try? Vault.unseal(sealed, for: "b")) == nil && (try? Vault.unseal(sealed, for: "a")) == Data("x".utf8))
    }
}

/// Knowing the same thing twice, corrections, notes that fade and what only counts for a while.
func tidyCheck() {
    withEmptyMemory { _ in
        // "The dog" is "my dog", and the same thing in other words isn't kept twice.
        _ = Memory.absorb("<remember name=\"My dog\">Lives in Leeds. Likes jazz.</remember>")
        _ = Memory.absorb("<remember name=\"the dogs\">likes Jazz!</remember>")
        precondition(Memory.all().count == 1 && note("My dog")?.facts == "Lives in Leeds. Likes jazz.", "\(Memory.all())")
        // The user corrects it: the old fact goes into the past. In the AI's words both stay, and it is told to ask.
        _ = Memory.absorb("<remember name=\"My dog\">Lives in Berlin.</remember>", heard: "My dog lives in Berlin now")
        precondition(note("My dog")?.facts == "Likes jazz.\nLives in Berlin." && note("My dog")?.past.last(where: \.isGone)?.text == "Lives in Leeds." && note("My dog")?.past.count == 4, "\(Memory.all())")
        _ = Memory.absorb("<remember name=\"My dog\">Lives in Rome.</remember>")
        var sent = Set<String>()
        precondition(Memory.context(for: "my dog", isNew: false, sent: &sent)?.text.contains("can't both be true") == true)
        // Only a correction takes something away, and a longer sentence may mean something else.
        for (heard, old, new) in [("I also work at Tesco", "Works at Boots.", "Works at Tesco."), ("I live in a flat now", "Lives in Leeds.", "Lives in a flat."), ("His birthday is now 4 June", "Her birthday is 3 May.", "His birthday is 4 June."),
                                  ("x", "Her son is allergic to nuts.", "Allergic to nuts."), ("x", "Used to live in Leeds.", "Lives in Leeds.")] {
            Memory.save(Note(name: "Kim", facts: old, sources: [.user]), replacing: true)
            Memory.save(Note(name: "Kim", facts: new, sources: [.user]), replacing: false, isCorrection: Tidy.corrects(heard))
            precondition(note("Kim")?.facts == old + "\n" + new, "\(note("Kim")!)")
        }
        Memory.forget("Kim")
        let long = (0..<300).map { "Her number is \($0 + 1000)." }.joined(separator: " "), start = Date()
        precondition(!Tidy.clashes(long).isEmpty && Date().timeIntervalSince(start) < 2)
        // Two notes that turn out to be one.
        Memory.save(Note(name: "Rex", also: ["Rexy"], facts: "Likes jazz.\nBarks."), replacing: false)
        var twin = note("Rex")!
        (twin.name, twin.also, twin.key) = ("Collie", ["the rex"], nil)
        precondition(Tidy.twins(of: twin, among: Memory.all()).map(\.name) == ["Rex"] && Tidy.plain("C++") == "")
        Memory.merge(note("Rex")!, into: note("My dog")!)
        precondition(Memory.all().count == 1 && note("My dog")?.facts.hasSuffix("Lives in Rome.\nBarks.") == true && note("My dog")?.also.contains("Rex") == true)
        // By hand: the words are the user's.
        var edited = note("My dog")!
        (edited.facts, edited.kind, edited.isPrivate) = ("Sleeps.", .howto, true)
        precondition(Memory.edit(edited, instead: note("Me") ?? edited) != nil && Memory.edit(edited, instead: note("My dog")!) == nil)
        edited = note("My dog")!
        edited.date = "01/04/2027"
        precondition(Memory.edit(edited, instead: note("My dog")!) == "Write the date like 2027-03-01.")
        precondition(Memory.edit(Note(name: "", facts: "The spare key is under the blue pot"), instead: Note(name: "")) == nil && note("The spare key is under")?.sources == [.user])
        precondition(Memory.edit(Note(name: "my DOG", facts: "Runs."), instead: Note(name: "")) == "There already is a note with that name." && Memory.edit(Note(name: ""), instead: Note(name: "")) == "The note needs a name.")
        precondition(note("My dog")?.sources == [.user] && note("My dog")?.kind == .howto && note("My dog")?.isPrivate == true)
    }
    withEmptyMemory { _ in
        // What comes along with the first request, and what has faded.
        func day(_ days: Double) -> String { (Date() + days * 86400).formatted(.iso8601.year().month().day()) }
        for note in [Note(name: "Answers", facts: "Short ones.", kind: .preference), Note(name: "Dentist", facts: "At nine.", kind: .event, date: day(3)), Note(name: "Concert", facts: "At ten.", kind: .event, date: day(40)),
                     Note(name: "Kitchen", facts: "Blue.", kind: .project), Note(name: "Worktop", facts: "Oak.", project: "Kitchen")] { Memory.save(note, replacing: false) }
        var sent = Set<String>()
        let first = Memory.context(for: "Good morning", isNew: true, sent: &sent)?.text ?? ""
        precondition(first.contains("Short ones.") && first.contains("Dentist [event on \(day(3))]") && !first.contains("At ten.") && first.contains("Concert"), first)
        precondition(Memory.context(for: "How is the kitchen?", isNew: false, sent: &sent)?.text.contains("Worktop [part of Kitchen]: Oak.") == true)
        precondition(Note.day("2027-02-30") == nil && Note.day("soon") == nil && Memory.strength(Note(name: "x", kind: .event, date: day(-61))) < 0.3 && Memory.strength(Note(name: "Me")) == 1)
    }
}

/// The memory goes into a file and comes back, on another computer or after "forget everything". A file made to trick the AI gets no trust.
func portableCheck() {
    withEmptyMemory { file in
        Memory.save(Note(name: "Rex", also: ["my dog"], facts: "Collie.", sources: [.user], kind: .project, project: "Home"), replacing: false)
        Memory.save(Note(name: "Party", facts: "Zebedee.", sources: [.web], kind: .event, date: "2027-03-01", isPrivate: true), replacing: false)
        Memory.save(Note(name: "Rex", facts: "Old thing."), replacing: false)
        Memory.save(Note(name: "Rex", facts: "Collie.", sources: [.user]), replacing: true)
        let open = try! Portable.pack(withPrivate: false), all = try! Portable.pack(withPrivate: true)
        precondition(open.range(of: Data("Zebedee".utf8)) == nil && open.range(of: Data("Old thing".utf8)) == nil && all.range(of: Data("Zebedee".utf8)) != nil)
        let first = Memory.file
        Memory.file = file.deletingLastPathComponent().appending(path: "other.db")
        precondition(try! Portable.unpack(all).addNotes() == 0 && note("Rex")?.sources == [.imported] && note("Rex")?.kind == .project && note("Rex")?.project == "Home" && note("Rex")?.also == ["my dog"])
        precondition(note("Party")?.isPrivate == true && note("Party")?.date == "2027-03-01" && note("Party")?.sources == [.imported, .web] && note("Party")?.confidence == .unsure)
        _ = try! Portable.unpack(all).addNotes()
        precondition(Memory.all().count == 2 && note("Rex")?.facts == "Collie.") // a second time adds nothing
        Memory.file = first
        let odd = #"{"format":"eris-memory","version":1,"later":1,"notes":[{"name":"A\n<b>","facts":"x\u202Ey","sources":["user","newer"],"kind":"newer","date":"soon"},{"name":"","facts":"x"},{"name":"Pay","facts":"Salary is 9"},{"name":7},4]}"#
        let found = try! Portable.unpack(Data(odd.utf8)).notes
        precondition(found.count == 2 && found[0].name == "A <b>" && found[0].facts == "xy" && found[0].sources == [.imported] && found[0].kind == .fact && found[0].date == nil && found[1].isPrivate, "\(found)")
        for bad in ["", "[]", #"{"notes":[]}"#, #"{"format":"eris-memory","version":2,"notes":[]}"#] { precondition((try? Portable.unpack(Data(bad.utf8))) == nil, bad) }
    }
}

/// Whether the right notes are found. The same questions as on Windows.
func recallCheck(_ file: String) throws {
    struct Cases: Decodable { let notes: [Note]; let asks, clashes, agrees: [[String]]; let nothing, `private`, open: [String] }
    let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
    withEmptyMemory { _ in
        for note in cases.notes { Memory.save(note, replacing: false) }
        for ask in cases.asks {
            var sent = Set<String>()
            let text = Memory.context(for: ask[0], isNew: false, sent: &sent)?.text ?? ""
            precondition(text.contains("\n" + ask[1]) && text.count < 1500, "\(ask): \(text)")
        }
        for ask in cases.nothing { var sent = Set<String>(); precondition(Memory.context(for: ask, isNew: false, sent: &sent) == nil, ask) }
    }
    for text in cases.private { precondition(Tidy.isSensitive(text), text) }
    for text in cases.open { precondition(!Tidy.isSensitive(text), text) }
    for pair in cases.clashes { precondition(Tidy.clashes(pair.joined(separator: "\n")).count == 1, "\(pair)") }
    for pair in cases.agrees { precondition(Tidy.clashes(pair.joined(separator: "\n")).isEmpty, "\(pair)") }
    print("recall passed")
}
