import Foundation

/// An AI service of the user's own: any address that speaks OpenAI's "Responses" protocol, such as LM Studio on this Mac, a computer at home or a paid one.
enum Service {
    /// What was typed as an address that requests can go to, or nil. Unencrypted only on this Mac and at home, because the key and the user's words travel with it.
    /// `asTyped` for a connection: encrypted everywhere but on this Mac, and with the path left alone.
    static func address(_ typed: String, asTyped: Bool = false) -> URL? {
        let isPlain = { asTyped ? isHere($0) : isNear($0) }
        let text = typed.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let bare = URLComponents(string: "http://" + text)?.host ?? ""
        guard var parts = URLComponents(string: text.contains("://") ? text : (isPlain(bare) ? "http://" : "https://") + text), let host = parts.host?.lowercased(), !host.isEmpty, let scheme = parts.scheme?.lowercased(),
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-:[]".contains($0)) }),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              scheme == "https" || scheme == "http" && isPlain(host) else { return nil }
        guard parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        (parts.scheme, parts.host) = (scheme, host)
        if asTyped { return parts.url }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        if parts.path.isEmpty { parts.path = "/v1" }
        return parts.url
    }
    private static func numbers(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0).map(Int.init) }
        return parts.count == 4 && !parts.contains(nil) ? parts.compactMap { $0 } : nil
    }
    static func isHere(_ host: String) -> Bool { ["localhost", "::1", "[::1]"].contains(host) || numbers(host)?.first == 127 }
    private static func isNear(_ host: String) -> Bool {
        if isHere(host) || host.hasSuffix(".local") { return true }
        guard let n = numbers(host) else { return false }
        return n[0] == 10 || n[0] == 192 && n[1] == 168 || n[0] == 172 && (16...31).contains(n[1])
    }

    static var url: URL? { address(Settings.serviceAddress) }
    static var isHere: Bool { url?.host.map(isHere) ?? false }
    static var isNear: Bool { url?.host.map(isNear) ?? false }
    static var title: String { url.map { url in url.host.map(isHere) == true ? "Local server" : url.host ?? "Other" } ?? "Other" }
    /// The key belongs to one place, so it never goes to another after the address was changed.
    private static var origin: String? { url.map { "\($0.scheme ?? "")://\($0.host ?? ""):\($0.port ?? 0)" } }

    // MARK: The key, which only the user enters. It is in the login keychain; see `Vault`.

    private static let name = "app.eris.ai-key"
    private static let lock = NSLock()
    private static var known: [String: String?] = [:]
    /// Grows with every new key, so that the connection is made anew.
    private(set) static var changes = 0
    static func isKey(_ text: String) -> Bool { text.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9._~+\/=:\-]{3,499}/#) != nil } // it goes into a line for `security`

    static var key: String? {
        guard let origin else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let key = known[origin] { return key }
        guard let (status, text) = try? Vault.run(["find-generic-password", "-a", origin, "-s", name, "-w"]), status == 0 || status == 44 else { return nil } // locked: ask again later
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        known[origin] = .some(status == 0 && isKey(key) ? key : nil)
        return known[origin] ?? nil
    }
    /// Nil removes it. Returns whether that worked.
    static func setKey(_ key: String?) -> Bool {
        guard let origin, key.map(isKey) ?? true else { return false }
        lock.lock(); defer { lock.unlock() }
        if let key { // not as an argument, which other programs can see
            _ = try? Vault.run(["-i"], input: "add-generic-password -U -a \"\(origin)\" -s \(name) -l \"Eris AI key\" -w \"\(key)\"\n")
        } else { _ = try? Vault.run(["delete-generic-password", "-a", origin, "-s", name]) }
        known[origin] = nil
        changes += 1
        let (status, kept) = (try? Vault.run(["find-generic-password", "-a", origin, "-s", name, "-w"])) ?? (-1, "")
        return key.map { status == 0 && kept.trimmingCharacters(in: .whitespacesAndNewlines) == $0 } ?? (status == 44)
    }
    /// For the checks, which never touch the keychain.
    static func pretend(key: String?) { if let origin { known[origin] = .some(key); changes += 1 } }

    // MARK: What it offers

    private(set) static var models: [String] = [] // at the last check

    private final class NoDetours: NSObject, URLSessionTaskDelegate { // another place must not get the key
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    /// Asks for the list of models, which costs nothing. Slow: call it off the main thread.
    static func missing() -> Missing? {
        guard let url else { return Missing(trouble: .noAddress, command: "") }
        var request = URLRequest(url: url.appending(path: "models"), timeoutInterval: 8)
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let done = DispatchSemaphore(value: 0)
        var status = 0, found: [String] = []
        let session = URLSession(configuration: .ephemeral, delegate: NoDetours(), delegateQueue: nil)
        session.dataTask(with: request) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let list = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [[String: Any]] ?? []
            found = list.compactMap { $0["id"] as? String }.sorted()
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 10)
        session.finishTasksAndInvalidate()
        DispatchQueue.main.async { models = found }
        if status == 0 { return Missing(trouble: .unreachable, command: "") }
        if status == 401 || status == 403 { return Missing(trouble: .signedOut, command: "") }
        let model = Settings.model(for: .custom)
        return model.isEmpty || !found.isEmpty && !found.contains(model) ? Missing(trouble: .noModel, command: "") : nil
    }

    /// In dollars, by the prices the user entered per million tokens. What it had read before may be cheaper, so this is the most it can be.
    static func cost(read: Int, written: Int) -> Double? {
        let (a, b) = Settings.servicePrices
        return a == nil && b == nil ? nil : (Double(read) * (a ?? 0) + Double(written) * (b ?? 0)) / 1_000_000
    }

    static func check() {
        for (typed, wanted) in [("localhost:1234", "http://localhost:1234/v1"), (" https://api.example.com/v1/ ", "https://api.example.com/v1"), ("openrouter.ai/api/v1", "https://openrouter.ai/api/v1"),
                                ("http://192.168.1.20:8080", "http://192.168.1.20:8080/v1"), ("studio.local:1234/v1", "http://studio.local:1234/v1"), ("http://[::1]:99/v1", "http://[::1]:99/v1"), ("HTTPS://API.example.com", "https://api.example.com/v1")] {
            precondition(address(typed)?.absoluteString == wanted, "\(typed) → \(address(typed)?.absoluteString ?? "nothing")")
        }
        for wrong in ["", "http://api.example.com/v1", "http://10.evil.com", "http://127.0.0.1.evil.com", "https://me:secret@example.com", "https://example.com/v1?key=x", "file:///etc", "ftp://localhost", "two words", "http://172.40.0.1", "http://localhost:99999"] {
            precondition(address(wrong) == nil, wrong)
        }
        precondition(isHere("127.0.0.1") && isHere("localhost") && !isHere("192.168.1.2") && !isHere("localhost.evil.com") && !isHere("127.evil.com"))
        precondition(isKey("sk-or-v1-abc123") && !isKey("a b") && !isKey("x\" -s other") && !isKey("line\nbreak") && !isKey("-w") && !isKey(""))
    }
}
