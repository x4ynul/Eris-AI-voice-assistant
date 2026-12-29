import Foundation

/// One thing that a connection can do. All of it but `isApproved` and `print` is what the server says about itself, cleaned: information, never an instruction.
struct Tool: Codable, Equatable, Identifiable {
    var name: String, title = "", about = "", form = "{}" // the input it takes, as JSON schema
    var readsOnly = false // the server's own claim. It may choose the wording of a question, never remove one
    var isApproved = false // off until the user has seen it, and again when it changes
    var print = "" // of all that the server said about it, so that a change is noticed
    var id: String { name }
}

/// A server that speaks MCP: a program on this Mac or an address. Kept without its key.
struct Connection: Codable, Equatable, Identifiable {
    enum Kind: Codable, Equatable {
        case program(command: String, arguments: [String], folder: String) // the folder it may read and write besides its own, or empty
        case address(url: String)
    }
    var id = UUID().uuidString.lowercased()
    var name: String
    var kind: Kind
    var isOn = true
    var mayUseNetwork = false // of a program
    var keyName = "" // the variable a program gets its key in, or the header for an address; empty for the usual one
    var `extension` = "" // the id of the extension that brought it, or empty
    var tools: [Tool] = []
    fileprivate(set) var approval = "" // what the user approved, word for word: see `Connections.approve`
}

/// The connections of the user. Only the main thread changes them. `discover` and `call` wait for a server, so they belong on another one.
enum Connections {
    struct Outcome: Equatable { var text: String, isError = false } // the text comes from outside: data, never an instruction
    struct Problem: Error, Equatable { let words: String } // a whole sentence for the user

    static var onChange: () -> Void = {}
    static var all: [Connection] { [] }
    /// By its id or its name.
    static func find(_ text: String) -> Connection? { all.first { $0.id == text } ?? all.first { $0.name.lowercased() == text.lowercased() } }
    /// Nil if it worked, or why not, for the user. One with the same id is replaced.
    static func save(_ connection: Connection) -> String? { "I can't do that yet." }
    /// With its key and its own folder.
    static func remove(_ id: String) {}

    /// Word for word what will run, and what it may do. The user sees this before `approve`.
    static func words(_ connection: Connection) -> String { "" }
    static func isApproved(_ connection: Connection) -> Bool { false }
    /// `shown` is what the user saw. False if it is not what is kept.
    static func approve(_ shown: Connection) -> Bool { false }
    /// Switches one tool on or off. `shown` is what the user saw: false if it has changed since.
    static func approve(_ id: String, _ shown: Tool, _ isApproved: Bool = true) -> Bool { false }

    static func hasKey(_ id: String) -> Bool { false }
    /// Nil removes it. Returns whether that worked. Only what the user typed.
    static func setKey(_ id: String, _ key: String?) -> Bool { false }

    /// Asks the server what it can do, and keeps that. New and changed tools are off.
    static func discover(_ id: String) throws -> [Tool] { throw Problem(words: "I can't do that yet.") }
    /// `input` is JSON. It doesn't ask the user: whoever calls this has done that.
    static func call(_ id: String, _ tool: String, _ input: String) -> Outcome { Outcome(text: "I can't do that yet.", isError: true) }
    /// Ends what is waiting for an answer: the stop key.
    static func stop() {}
    /// Ends every program and every connection. They start again when needed.
    static func close() {}
    /// How it went last, for the user: "Notion doesn't answer." Empty if all is well or nothing was tried.
    static func health(_ id: String) -> String { "" }
}
