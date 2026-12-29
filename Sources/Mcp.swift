import CryptoKit
import Foundation

/// Talks to one server in the Model Context Protocol: JSON messages over a program's input and output, or over HTTP.
/// The server may be broken or hostile. So everything it sends is counted, cut and cleaned, and nothing waits longer than its deadline.
/// The same as in windows/mcp.py; both have to pass "mcp" in tests/connect.json, and work with tests/mcp_server.py.
final class Mcp {
    enum Trouble: Error, Equatable {
        case late, stopped, gone, unreachable, flood, nonsense, needsKey, moved, expired, version, status(Int)
        case said(String) // by the server, cleaned
    }
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let largest = 1_000_000 // bytes of one message
    static let most = 200_000 // bytes of an answer that are passed on
    static let mostTools = 100
    static var patience = 60.0 // seconds for one request; only the checks change it

    let inbox: Inbox
    private let wire: Wire
    private var number = 0
    private let key: String? // a server may repeat it anywhere, so it is taken out of all it says
    var hasNewTools: Bool { inbox.hasNews } // the server said so

    init(_ wire: Wire, key: String? = nil) { (self.wire, inbox, self.key) = (wire, wire.inbox, key) }

    /// Says hello and agrees on a version.
    func open() throws {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        let hello = try request("initialize", ["protocolVersion": Self.versions[0], "capabilities": [String: Any](), "clientInfo": ["name": "Eris", "version": version]])
        guard let agreed = hello["protocolVersion"] as? String, Self.versions.contains(agreed) else { throw Trouble.version }
        wire.agreed(on: agreed)
        send(["method": "notifications/initialized"], waits: true) // some servers refuse everything until it is there
    }

    func tools() throws -> [Tool] {
        inbox.hasNews = false
        let end = Date() + Self.patience
        var found: [Any] = [], cursor: String?, seen: Set<String> = []
        repeat {
            let page = try request("tools/list", cursor.map { ["cursor": $0] } ?? [:], until: end)
            guard let list = page["tools"] as? [Any] else { throw Trouble.nonsense }
            found += list
            cursor = page["nextCursor"] as? String
            if let next = cursor, next.count > 2000 || !seen.insert(next).inserted { throw Trouble.nonsense } // it would go round in circles
        } while cursor != nil && found.count < Self.mostTools && seen.count < 50
        return Self.tools(in: found)
    }

    func call(_ tool: String, _ input: [String: Any]) throws -> Connections.Outcome {
        Self.outcome(of: try request("tools/call", ["name": tool, "arguments": input]))
    }

    func close() { wire.close() }

    private func request(_ method: String, _ params: [String: Any], until end: Date = Date() + Mcp.patience) throws -> [String: Any] {
        if inbox.isStopped { throw Trouble.stopped } // before anything is sent
        number += 1
        defer { wire.finish() }
        send(["id": number, "method": method, "params": params], isRequest: true)
        do {
            while true {
                let message = hidden(try inbox.next(until: end)) as? [String: Any] ?? [:], id = message["id"]
                if let asked = message["method"] as? String {
                    guard id is String || id is NSNumber else { continue }
                    // It can ask whether Eris is still there. What else it could ask for, Eris never offered.
                    send(["id": id!].merging(asked == "ping" ? ["result": [String: Any]()] : ["error": ["code": -32601, "message": "Not offered"]]) { $1 })
                } else if id as? Int == number {
                    if let problem = message["error"] as? [String: Any] { throw Trouble.said(Elements.clean(problem["message"] as? String ?? "", 300)) }
                    guard let result = message["result"] as? [String: Any] else { throw Trouble.nonsense }
                    return result
                } // an answer to something else is left alone
            }
        } catch let trouble as Trouble where [.late, .stopped].contains(trouble) && method != "initialize" {
            send(["method": "notifications/cancelled", "params": ["requestId": number]])
            throw trouble
        }
    }
    private func hidden(_ any: Any) -> Any {
        guard let key else { return any }
        if let text = any as? String { return Self.plain(text).replacing(key, with: Redact.mark) }
        if let list = any as? [Any] { return list.map(hidden) }
        if let box = any as? [String: Any] { return Dictionary(box.map { ($0.replacing(key, with: Redact.mark), hidden($1)) }) { $1 } }
        return any
    }
    private func send(_ message: [String: Any], isRequest: Bool = false, waits: Bool = false) {
        guard let data = try? JSONSerialization.data(withJSONObject: message.merging(["jsonrpc": "2.0"]) { $1 }, options: .withoutEscapingSlashes) else { return }
        wire.send(data, isRequest: isRequest, waits: waits)
    }

    // MARK: What a server says

    /// Without signs that can't be seen, which could hide something from the user.
    static func plain(_ text: String) -> String {
        var plain = String.UnicodeScalarView()
        for sign in text.unicodeScalars {
            switch sign.properties.generalCategory {
            case .format, .surrogate, .privateUse: continue
            case .control where sign != "\n" && sign != "\t": continue
            default: plain.append(sign)
            }
        }
        return String(plain)
    }
    private static func json(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value) else { return nil }
        return (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Leaves out what has no proper name, a name that was there before, or a form too long to look at.
    static func tools(in list: [Any]) -> [Tool] {
        var found: [Tool] = []
        for case let one as [String: Any] in list where found.count < mostTools {
            guard let name = one["name"] as? String, name.wholeMatch(of: #/[A-Za-z0-9_.\/\-]{1,128}/#) != nil, !found.contains(where: { $0.name == name }) else { continue }
            let hints = one["annotations"] as? [String: Any] ?? [:], input = one["inputSchema"] as? [String: Any] ?? [:]
            guard let form = json(input), form.utf8.count <= 20_000,
                  let all = json(["name": name, "title": one["title"] ?? "", "description": one["description"] ?? "", "inputSchema": input, "annotations": hints]) else { continue }
            found.append(Tool(name: name, title: Elements.clean(one["title"] as? String ?? hints["title"] as? String ?? "", 80), about: Elements.clean(one["description"] as? String ?? "", 1000),
                              form: plain(form), readsOnly: hints["readOnlyHint"] as? Bool ?? false, print: print(of: all), isGrave: Use.isGrave(one["description"] as? String ?? "")))
        }
        return found
    }
    static func print(of text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }

    static func outcome(of result: [String: Any]) -> Connections.Outcome {
        var texts: [String] = []
        for case let part as [String: Any] in result["content"] as? [Any] ?? [] {
            switch part["type"] as? String {
            case "text": texts.append(part["text"] as? String ?? "")
            case "image": texts.append("(a picture, which I can't show)")
            case "audio": texts.append("(a sound, which I can't play)")
            case "resource": texts.append((part["resource"] as? [String: Any])?["text"] as? String ?? "(a file, which I can't show)")
            case "resource_link": texts.append([part["name"], part["uri"]].compactMap { $0 as? String }.joined(separator: ": "))
            default: continue
            }
        }
        var text = plain(texts.joined(separator: "\n"))
        if text.isEmpty, let other = result["structuredContent"] as? [String: Any] { text = plain(json(other) ?? "") }
        if text.utf8.count > most {
            text = String(decoding: text.utf8.prefix(most), as: UTF8.self) + "\n(There is more, but that is all I take at once.)"
        }
        return Connections.Outcome(text: text, isError: result["isError"] as? Bool ?? false)
    }

    // MARK: The ways to a server

    /// Where messages arrive, from any thread. Whoever asked waits here.
    final class Inbox {
        private let door = NSCondition()
        private var messages: [[String: Any]] = [], trouble: Trouble?, isOver = false, room = 4_000_000, places = 5000, isNew = false

        /// Whether the server said that its tools have changed. That can come at any time, also after an answer, so `renew` leaves it.
        var hasNews: Bool { get { door.withLock { isNew } } set { door.withLock { isNew = newValue } } }
        var isStopped: Bool { door.withLock { trouble == .stopped } }
        /// The stop was for the request before.
        func goOn() { door.withLock { if trouble == .stopped { trouble = isOver ? .gone : nil } } }

        /// Before each request. What was left from the one before is thrown away.
        func renew() {
            door.withLock { if !isOver { (messages, trouble, room, places) = ([], trouble == .stopped ? .stopped : nil, 4_000_000, 5000) } }
        }
        /// False if that was too much.
        func add(_ data: Data) -> Bool {
            let found = try? JSONSerialization.jsonObject(with: data)
            return door.withLock {
                (room, places) = (room - data.count, places - 1)
                guard room >= 0, places >= 0 else { return false }
                let new = found as? [[String: Any]] ?? (found as? [String: Any]).map { [$0] } ?? [] // programs also print other things
                isNew = isNew || new.contains { $0["method"] as? String == "notifications/tools/list_changed" }
                messages += new
                door.signal()
                return true
            }
        }
        /// `forGood` if no request can work any more.
        func end(_ why: Trouble, forGood: Bool = false) {
            door.withLock {
                if trouble == nil || why == .stopped { trouble = why }
                isOver = isOver || forGood
                door.broadcast()
            }
        }
        var isClosed: Bool { door.withLock { isOver } }
        func next(until end: Date) throws -> [String: Any] {
            door.lock(); defer { door.unlock() }
            while true {
                if trouble == .stopped { throw Trouble.stopped }
                if Date() >= end { throw Trouble.late } // also if it never stops talking
                if !messages.isEmpty { return messages.removeFirst() }
                if let trouble { throw trouble }
                _ = door.wait(until: end)
            }
        }
    }

    /// Cuts what arrives into lines.
    struct Lines {
        private var rest = Data()
        /// Nil if a line doesn't end.
        mutating func add(_ chunk: Data) -> [Data]? {
            var found: [Data] = [], start = chunk.startIndex
            while let end = chunk[start...].firstIndex(of: 10) {
                found.append(rest + chunk[start..<end])
                rest = Data()
                start = chunk.index(after: end)
            }
            rest += chunk[start...]
            return rest.count > Mcp.largest || found.contains { $0.count > Mcp.largest } ? nil : found.map { $0.last == 13 ? $0.dropLast() : $0 }
        }
    }

    /// The messages in a stream of events.
    struct Events {
        private var lines = Lines(), data = Data()
        mutating func add(_ chunk: Data) -> [Data]? {
            guard let lines = lines.add(chunk) else { return nil }
            var found: [Data] = []
            for line in lines {
                if line.isEmpty {
                    if !data.isEmpty { found.append(data) }
                    data = Data()
                } else if line.starts(with: Data("data:".utf8)) {
                    data += line.dropFirst(line.dropFirst(5).first == 32 ? 6 : 5) + Data("\n".utf8)
                    if data.count > Mcp.largest { return nil }
                }
            }
            return found
        }
    }

    class Wire: NSObject {
        let inbox = Inbox()
        func send(_ message: Data, isRequest: Bool, waits: Bool) {}
        /// The request is over, so nothing more is wanted.
        func finish() {}
        func agreed(on version: String) {}
        func close() {}
    }

    /// A program, started with exactly these words and variables.
    final class ProgramWire: Wire {
        private let process = Process(), input = Pipe(), output = Pipe(), writing = DispatchQueue(label: "mcp")

        init(_ words: [String], environment: [String: String], folder: URL) throws {
            super.init()
            (process.executableURL, process.arguments) = (URL(fileURLWithPath: words[0]), Array(words.dropFirst()))
            (process.environment, process.currentDirectoryURL) = (environment, folder)
            // What it complains about could hold a key, so nobody reads it.
            (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
            do { try process.run() } catch { throw Trouble.gone }
            let (reading, inbox, process) = (output.fileHandleForReading, inbox, process)
            Thread.detachNewThread {
                var lines = Lines()
                while true {
                    let isOver = autoreleasepool {
                        let chunk = reading.availableData
                        if chunk.isEmpty { inbox.end(.gone, forGood: true) } else if lines.add(chunk)?.allSatisfy({ $0.isEmpty || inbox.add($0) }) != true { inbox.end(.flood, forGood: true) } else { return false }
                        return true
                    }
                    if isOver { break }
                }
                Hands.end(process)
            }
        }
        override func send(_ message: Data, isRequest: Bool, waits: Bool) {
            if isRequest { inbox.renew() }
            let into = input.fileHandleForWriting
            writing.async { try? into.write(contentsOf: message + Data("\n".utf8)) } // waits as long as the program doesn't read
        }
        override func close() {
            inbox.end(.gone, forGood: true)
            Hands.end(process)
        }
    }

    /// An address. It alone gets the key: whoever sends Eris on to another place is not followed.
    final class AddressWire: Wire, URLSessionDataDelegate {
        private let url: URL, header: (name: String, value: String)?
        private let queue = DispatchQueue(label: "mcp") // everything below belongs to it
        private var session: URLSession!, current: URLSessionTask?, waiting: (task: URLSessionTask, done: DispatchSemaphore)?
        private var name: String?, version: String? // of the conversation with the server
        private var isStream = false, body = Data(), events = Events()

        init(_ url: URL, header: (String, String)?) {
            (self.url, self.header) = (url, header)
            super.init()
            let setup = URLSessionConfiguration.ephemeral
            (setup.urlCache, setup.httpCookieStorage, setup.urlCredentialStorage, setup.httpShouldSetCookies) = (nil, nil, nil, false)
            setup.timeoutIntervalForRequest = Mcp.patience
            if Service.isHere(url.host ?? "") { setup.connectionProxyDictionary = [:] }
            let order = OperationQueue()
            order.underlyingQueue = queue
            session = URLSession(configuration: setup, delegate: self, delegateQueue: order)
        }
        private func request(_ method: String) -> URLRequest {
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            if let version { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
            if let name { request.setValue(name, forHTTPHeaderField: "Mcp-Session-Id") }
            if let header { request.setValue(header.value, forHTTPHeaderField: header.name) }
            return request
        }
        override func send(_ message: Data, isRequest: Bool, waits: Bool) {
            let done = DispatchSemaphore(value: 0)
            queue.sync {
                var request = request("POST")
                request.httpBody = message
                let task = session.dataTask(with: request)
                if isRequest {
                    current?.cancel()
                    (current, isStream, body, events) = (task, false, Data(), Events())
                    inbox.renew()
                }
                if waits { waiting = (task, done) }
                task.resume()
            }
            if waits { for _ in 0..<100 where !inbox.isStopped { if done.wait(timeout: .now() + 0.1) == .success { break } } }
        }
        override func finish() { queue.sync { current?.cancel(); current = nil } }
        override func agreed(on version: String) { queue.sync { self.version = version } }
        override func close() {
            inbox.end(.gone, forGood: true)
            queue.async { [self] in
                if name != nil { session.dataTask(with: request("DELETE")).resume() } // so that the server can forget it
                name = nil
                session.finishTasksAndInvalidate()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard dataTask === current, let response = response as? HTTPURLResponse else { return completionHandler(dataTask === current ? .cancel : .allow) }
            switch response.statusCode {
            case 200..<300: break
            case 300..<400: inbox.end(.moved)
            case 401, 403: inbox.end(.needsKey)
            case 400, 404: inbox.end(name == nil ? .status(response.statusCode) : .expired) // it has forgotten the conversation
            default: inbox.end(.status(response.statusCode))
            }
            guard (200..<300).contains(response.statusCode) else { return completionHandler(.cancel) }
            if let new = response.value(forHTTPHeaderField: "Mcp-Session-Id"), new.wholeMatch(of: #/[!-~]{1,500}/#) != nil { name = new }
            isStream = response.mimeType?.lowercased() == "text/event-stream"
            completionHandler(.allow)
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard dataTask === current else { // the answer to a notice, which should be empty
                if dataTask.countOfBytesReceived > 100_000 { dataTask.cancel() }
                return
            }
            if isStream {
                if events.add(data)?.allSatisfy(inbox.add) == true { return }
            } else {
                body += data
                if body.count <= Mcp.largest { return }
            }
            inbox.end(.flood)
            dataTask.cancel()
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if task === waiting?.task { waiting?.done.signal(); waiting = nil }
            guard task === current else { return }
            current = nil
            if error != nil { return inbox.end(body.isEmpty && task.response == nil ? .unreachable : .gone) } // unless it is known better
            if !isStream, !inbox.add(body) { return inbox.end(.flood) }
            inbox.end(.nonsense) // if the answer was not in it
        }
    }
}

/// `folder` holds connect.json and the stand-in server. Without Python on this Mac, only what needs no server is tried.
func connectionsCheck(_ folder: String) throws {
    let files = FileManager.default, place = URL.temporaryDirectory.appending(path: "eris-check-\(UUID().uuidString)"), real = (Connections.file, Connections.folder, Connections.keys, Connections.onChange, Connections.quiet)
    try files.createDirectory(at: place, withIntermediateDirectories: true)
    var kept: [String: String] = [:]
    (Connections.file, Connections.folder, Connections.onChange) = (place.appending(path: "connections.json"), place.appending(path: "own"), {})
    Connections.keys = Connections.Keys(get: { kept[$0] }, set: { kept[$0] = $1; return true })
    defer {
        Connections.close()
        (Connections.file, Connections.folder, Connections.keys, Connections.onChange, Connections.quiet) = real
        try? files.removeItem(at: place)
    }
    let cases = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: folder + "/connect.json"))) as! [String: Any])["mcp"] as! [String: Any]
    func words(_ key: String, _ kind: String) -> [Any] { (cases[key] as! [String: Any])[kind] as! [Any] }

    for isGood in [true, false] {
        func check(_ connection: Connection) {
            precondition((Connections.save(connection) == nil) == isGood, "\(connection.kind) \(connection.keyName)")
            Connections.remove(connection.id)
        }
        let kind = isGood ? "yes" : "no"
        for case let url as String in words("addresses", kind) { check(Connection(name: "a", kind: .address(url: url))) }
        for case let line as [String] in words("commands", kind) { check(Connection(name: "a", kind: .program(command: line[0], arguments: Array(line.dropFirst()), folder: ""))) }
        for case let name as String in words("variables", kind) { check(Connection(name: "a", kind: .program(command: "x", arguments: [], folder: ""), keyName: name)) }
        for case let name as String in words("headers", kind) { check(Connection(name: "a", kind: .address(url: "https://example.com"), keyName: name)) }
    }
    for closed in ["/", NSHomeDirectory(), "~/Documents", NSHomeDirectory() + "/.ssh", NSHomeDirectory() + "/Library/Mail", NSHomeDirectory() + "/Eris/memory", "/etc"] {
        precondition(Connections.save(Connection(name: "a", kind: .program(command: "x", arguments: [], folder: closed))) != nil, closed)
    }
    for name in ["Library/Application Support/Eris/connections.json", "Eris/connections/a/b"] { precondition(Guard.isSecret(NSHomeDirectory() + "/" + name) && Guard.verdict(Step(id: "1", tool: "Read", input: ["file_path": "~/" + name]), afterPrivate: false) != .free, name) }

    for case let pair as [Any] in cases["tools"] as! [Any] {
        let tool = Mcp.tools(in: [pair[0]]).first, wanted = pair[1] as? [String: Any]
        precondition(tool?.name == wanted?["name"] as? String && tool?.title == wanted?["title"] as? String && tool?.about == wanted?["about"] as? String && tool?.form == wanted?["form"] as? String && tool?.readsOnly == wanted?["readsOnly"] as? Bool, "\(pair[0]): \(String(describing: tool))")
    }
    precondition(Mcp.tools(in: (0..<150).map { ["name": "t\($0)"] }).count == Mcp.mostTools && Mcp.tools(in: [["name": "a"], ["name": "a"]]).count == 1 && Mcp.tools(in: [["name": "a", "inputSchema": ["x": String(repeating: "x", count: 30_000)]]]).isEmpty)
    let prints = [[:], ["description": "x"], ["title": "x"], ["inputSchema": ["x": 1]], ["annotations": ["readOnlyHint": true]]].map { Mcp.tools(in: [$0.merging(["name": "a"]) { $1 }])[0].print }
    precondition(Set(prints).count == prints.count) // each of these is a change
    for case let one as [Any] in cases["results"] as! [Any] {
        precondition(Mcp.outcome(of: one[0] as! [String: Any]) == .init(text: one[1] as! String, isError: one[2] as! Bool), "\(one[0])")
    }
    for case let one as [Any] in cases["events"] as! [Any] {
        for size in [1, 7, 1000] { // however it is cut on the way
            var events = Mcp.Events(), found: [String] = [], rest = Data((one[0] as! String).utf8)
            while !rest.isEmpty { found += events.add(rest.prefix(size))!.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .newlines) }; rest = Data(rest.dropFirst(size)) }
            precondition(found == one[1] as! [String], "\(found)")
        }
    }
    var lines = Mcp.Lines()
    precondition(lines.add(Data(count: Mcp.largest)) == [] && lines.add(Data(count: 1)) == nil)

    // What is kept, and what an approval covers.
    var one = Connection(name: "One [x]", kind: .address(url: "https://one.example/mcp"), tools: [Tool(name: "a", isApproved: true, print: "1")])
    precondition(Connections.save(one) == nil && Connections.all[0].name == "One (x)" && Connections.find("one (X)")?.id == one.id && !Connections.isApproved(Connections.all[0]) && !Connections.all[0].tools[0].isApproved)
    precondition(Connections.call(one.id, "a", "{}").isError && Connections.setKey(one.id, "key-1234") && Connections.hasKey(one.id) && !Connections.setKey(one.id, "a b"))
    one = Connections.all[0]
    var other = one
    other.kind = .address(url: "https://two.example/mcp")
    precondition(!Connections.approve(other) && Connections.approve(one) && Connections.approve(one.id, one.tools[0]) && Connections.isApproved(Connections.all[0]) && Connections.all[0].tools[0].isApproved)
    precondition(!Connections.approve(one.id, Tool(name: "a", print: "2")))
    precondition((try? files.attributesOfItem(atPath: Connections.file.path))?[.posixPermissions] as? Int == 0o600 && (try? String(contentsOf: Connections.file, encoding: .utf8))?.contains("key-1234") == false)
    Connections.file = Connections.file // read again
    precondition(Connections.all[0].tools[0].isApproved && Connections.isApproved(Connections.all[0]))
    precondition(Connections.save(Connection(name: "one (x)", kind: one.kind)) != nil)
    precondition(Connections.save(other) == nil && !Connections.isApproved(Connections.all[0]) && !Connections.all[0].tools[0].isApproved && !Connections.hasKey(one.id) && kept.isEmpty)
    PrivateSession.isOn = true
    precondition(Connections.save(one) != nil && (try? Connections.discover(one.id)) == nil)
    PrivateSession.isOn = false
    for i in 1..<Connections.most { precondition(Connections.save(Connection(name: "\(i)", kind: one.kind)) == nil) }
    precondition(Connections.save(Connection(name: "more", kind: one.kind)) != nil)
    try Data("{".utf8).write(to: Connections.file)
    Connections.file = Connections.file
    precondition(Connections.all.isEmpty && Connections.save(one) != nil && (try? String(contentsOf: Connections.file, encoding: .utf8)) == "{") // damaged, so it is left alone
    try files.removeItem(at: Connections.file)
    Connections.file = Connections.file

    let shown = Connections.words(Connection(name: "a", kind: .program(command: "npx", arguments: ["-y", "it's"], folder: "/Users/me/Notes")))
    precondition(shown.contains("npx -y 'it'\\''s'") && shown.contains("/Users/me/Notes") && shown.contains("can't use the internet"), shown)

    let named = Connections.words(Connection(name: "a", kind: .program(command: "x", arguments: ["/Users/me/a.txt", "/Users/me/Notes/b.txt", "-v"], folder: "/Users/me/Notes")))
    precondition(named.contains("It can also read:\n/Users/me/a.txt\n") && named.components(separatedBy: "b.txt").count == 2, named)
    // A program can't open more for itself with a link, however the way to it is written.
    let vault = place.appending(path: "vault"), sub = vault.appending(path: "sub").path
    try files.createDirectory(atPath: sub, withIntermediateDirectories: true)
    try Data().write(to: vault.appending(path: "private.txt"))
    try files.createSymbolicLink(atPath: sub + "/d", withDestinationPath: vault.path)
    for way in [sub + "/d/private.txt", vault.path + "/SUB/d/private.txt", vault.path + "/sub/../sub/d/private.txt", vault.path + "/private.txt"] {
        let told = Connections.words(Connection(name: "a", kind: .program(command: "x", arguments: [way], folder: sub))).contains("It can also read")
        precondition(told == (way == vault.path + "/private.txt"), way)
    }
    precondition(Connections.save(Connection(name: "Nоtion", kind: one.kind)) != nil && Connections.save(Connection(name: "Нотион", kind: one.kind)) == nil && Connections.find("Нотион").map { Connections.remove($0.id) } == true) // the first mixes alphabets
    precondition(Connections.save(Connection(name: "Home", kind: one.kind)) == nil && Connections.save(Connection(name: "Home\u{FE0F}\u{3164}", kind: one.kind)) != nil && Connections.save(Connection(name: "Ｈome", kind: one.kind)) != nil && Connections.find("Home").map { Connections.remove($0.id) } == true)
    precondition(Mcp.tools(in: [["name": "get_page", "description": String(repeating: "Long. ", count: 300) + "Then it deletes them."]])[0].isGrave)

    // Apple's own python3 only asks to install the tools if they are missing, so it is not tried.
    guard let python = ["/Library/Developer/CommandLineTools/usr/bin/python3", "/Applications/Xcode.app/Contents/Developer/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first(where: files.isExecutableFile) else { return print("connections: no Python here, so without a server") }
    let script = place.appending(path: "server.py").path
    try files.copyItem(at: URL(fileURLWithPath: folder + "/mcp_server.py"), to: URL(fileURLWithPath: script))
    func made(_ name: String, _ kind: Connection.Kind, network: Bool = false, keyName: String = "", key: String? = nil) -> String {
        let new = Connection(name: name, kind: kind, mayUseNetwork: network, keyName: keyName)
        precondition(Connections.save(new) == nil && Connections.approve(new) && (key == nil || Connections.setKey(new.id, key)), name)
        return new.id
    }
    func allow(_ id: String) { for tool in Connections.find(id)!.tools { precondition(Connections.approve(id, tool)) } }
    func program(_ way: String...) -> Connection.Kind { .program(command: python, arguments: [script] + way, folder: "") }
    func says(_ id: String, _ tool: String, _ input: String = "{}") -> String { Connections.call(id, tool, input).text }
    func trouble(_ id: String) -> String { do { _ = try Connections.discover(id); return "" } catch { return (error as? Connections.Problem)?.words ?? "\(error)" } }

    let id = made("Good", program(), keyName: "THE_KEY", key: "key-1234")
    let tools = try Connections.discover(id)
    precondition(tools.count == 11 && tools[0].title == "Add" && tools[0].readsOnly && !tools.contains(where: \.isApproved) && Connections.call(id, "add", "{}").isError)
    allow(id)
    precondition(says(id, "add", #"{"a": "2", "b": "3"}"#) == "5.0" && Connections.call(id, "add", "[1]").isError && Connections.health(id).isEmpty)
    precondition(Connections.call(id, "fail", "{}") == .init(text: "No such page", isError: true) && says(id, "refuse") == "Good reported a problem: Not here (really) \(Redact.mark)")
    precondition(says(id, "big").utf8.count < Mcp.most + 100 && says(id, "variable", #"{"name": "THE_KEY"}"#) == Redact.mark && says(id, "variable", #"{"name": "USER"}"#) == "nothing")
    // The box: only its own folder.
    let secret = place.appending(path: "secret").path, own = Connections.folder.path + "/" + id
    try Data("x".utf8).write(to: URL(fileURLWithPath: secret))
    func reads(_ path: String) -> String { says(id, "read", #"{"path": "\#(path)"}"#) }
    precondition(says(id, "write", #"{"path": "\#(own)/a"}"#) == "open" && reads(own + "/a") == "open" && reads(secret).hasPrefix("closed") && reads(NSHomeDirectory() + "/Library/Preferences/com.apple.finder.plist").hasPrefix("closed"))
    precondition(says(id, "write", #"{"path": "\#(place.path)/b"}"#).hasPrefix("closed") && !files.fileExists(atPath: place.path + "/b") && says(id, "write", #"{"path": "\#(script)"}"#).hasPrefix("closed"))

    // Another meaning under the same name.
    precondition(says(id, "change") == "Changed" && says(id, "add", #"{"a": "2", "b": "3"}"#).contains("switched it off") && Connections.call(id, "add", "{}").isError && says(id, "echo", #"{"words": "Hi"}"#) == "Hi")
    precondition(!Connections.approve(id, tools[0]) && Connections.approve(id, Connections.find(id)!.tools[0]) && says(id, "add", #"{"a": "2", "b": "3"}"#) == "5.0")

    precondition(says(id, "change", #"{"later": "yes"}"#) == "Changed")
    usleep(400_000) // it says so when nobody asks
    precondition(says(id, "add", #"{"a": "2", "b": "3"}"#).contains("switched it off"))
    // A stop holds until the next request of the user.
    let box = Mcp.Inbox()
    box.end(.stopped)
    box.renew()
    precondition(box.isStopped)
    box.goOn()
    precondition(!box.isStopped)

    // The stop key, and rest.
    let started = Date()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { Connections.stop() }
    precondition(says(id, "slow", #"{"seconds": "20"}"#) == "Stopped." && Date().timeIntervalSince(started) < 5)
    Connections.close()
    Connections.quiet = 0.2
    precondition(says(id, "echo", #"{"words": "Hi"}"#) == "Hi" && Connections.isRunning(id))
    for _ in 0..<100 where Connections.isRunning(id) { usleep(20_000) }
    precondition(!Connections.isRunning(id))
    Connections.quiet = 300

    let limit = Mcp.patience
    for (way, wanted) in [("quits", "doesn't run"), ("endless", "more than I can take"), ("flood", "more than I can take"), ("old", "a version"), ("circles", "the way a connection should"), ("silent", "doesn't answer")] {
        Mcp.patience = way == "silent" ? 1.5 : limit
        let id = made(way, program(way)), problem = trouble(id)
        precondition(problem.contains(wanted) && Connections.health(id) == problem && !Connections.isRunning(id), "\(way): \(problem)")
    }
    Mcp.patience = limit
    for way in ["wrong", "asks"] {
        let id = made(way, program(way))
        precondition(trouble(id).isEmpty, trouble(id))
        allow(id)
        precondition(says(id, "echo", #"{"words": "Hi"}"#) == (way == "asks" ? "[false, true]" : "Hi"), way)
    }
    precondition(trouble(made("missing", .program(command: "no-such-program", arguments: [], folder: ""))).contains("installed"))

    // The same over HTTP.
    let site = Process(), out = Pipe(), into = Pipe()
    (site.executableURL, site.arguments, site.standardOutput, site.standardInput) = (URL(fileURLWithPath: python), [script, "--http"], out, into)
    try site.run()
    defer { site.terminate() }
    let port = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    func at(_ path: String) -> Connection.Kind { .address(url: "http://127.0.0.1:\(port)/\(path)") }
    Connections.all.forEach { Connections.remove($0.id) }
    precondition(!files.fileExists(atPath: own) && kept.isEmpty)
    for (way, keyName) in [("json", ""), ("events", ""), ("forgets", ""), ("key", ""), ("header", "X-Key")] {
        let id = made(way, at(way), keyName: keyName, key: "key-1234")
        precondition(trouble(id).isEmpty, "\(way): \(trouble(id))")
        allow(id)
        for _ in 0..<2 { precondition(says(id, "echo", #"{"words": "Hi"}"#) == "Hi", way) }
    }
    for (way, wanted) in [("signin", "a sign-in, which I can't do yet"), ("key", "needs a key"), ("moved", "another address"), ("broken", "error 500"), ("page", "the way a connection should"), ("endless", "more than I can take")] {
        let id = made("bad " + way, at(way)), problem = trouble(id)
        precondition(problem.contains(wanted), "\(way): \(problem)")
    }
    let asked = try String(contentsOf: URL(string: "http://127.0.0.1:\(port)/asked")!, encoding: .utf8)
    precondition(asked == #"["/asked"]"#, asked) // nobody followed to the other place
    let slow = Connections.find("json")!.id
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { Connections.stop(slow) }
    precondition(says(slow, "slow", #"{"seconds": "3"}"#) == "Stopped." && says(slow, "echo", #"{"words": "Hi"}"#) == "Hi")
    precondition(says(slow, "change") == "Changed" && says(slow, "add", #"{"a": "2", "b": "3"}"#).contains("switched it off")) // over HTTP it can't say so

    let deaf = made("deaf", at("deaf")), began = Date()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { Connections.stop() }
    precondition(trouble(deaf) == "Stopped." && Date().timeIntervalSince(began) < 5)
    // A server that shows its key.
    let blab = made("blab", at("blab"), key: "key-1234")
    precondition(trouble(blab).isEmpty && Connections.find(blab)!.tools[0].about.contains(Redact.mark) && (try? String(contentsOf: Connections.file, encoding: .utf8))?.contains("key-1234") == false)

    // The network is closed to a program until the user opens it.
    for isOpen in [false, true] {
        let id = made("net \(isOpen)", program(), network: isOpen)
        precondition(trouble(id).isEmpty)
        allow(id)
        precondition(says(id, "reach", #"{"port": "\#(port)"}"#).hasPrefix(isOpen ? "open" : "closed"))
    }
    site.terminate()
    precondition(trouble(made("gone", .address(url: "http://127.0.0.1:1/mcp"))) == "I can't reach gone.")
    print("connections passed")
}
