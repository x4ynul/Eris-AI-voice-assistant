import Foundation

/// A short log for bug reports, one JSON object per line.
///
/// It takes only texts that are written in this program, and numbers. So a request, an answer, a path or a key can't get in, not even by mistake.
enum Log {
    static let place = URL.applicationSupportDirectory.appending(path: "Eris/log.jsonl")
    static var file: URL? // set once the app opens, so that a self-check writes nothing
    static var limit = 200_000 // bytes. The one before is kept as well
    private static let writing = DispatchQueue(label: "log")

    static func add(_ event: StaticString, _ problem: Error? = nil, _ numbers: KeyValuePairs<StaticString, Double> = [:]) {
        guard let file, !PrivateSession.isOn else { return }
        var line: [String: Any] = ["time": Date().formatted(.iso8601), "event": event.description]
        for (name, number) in numbers where number.isFinite { line[name.description] = Decimal(string: String(format: "%.1f", number)) } // a Double would be written as 29.199999999999999
        if let problem = problem as NSError? { line["problem"] = "\(problem.domain) \(problem.code)" } // its text could name a file
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        writing.async { // if this fails, there is nowhere to say so
            let files = FileManager.default
            if let size = (try? files.attributesOfItem(atPath: file.path))?[.size] as? Int, size > limit {
                try? files.removeItem(at: old(file))
                try? files.moveItem(at: file, to: old(file))
            }
            if !files.fileExists(atPath: file.path) {
                try? files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data + Data("\n".utf8))
        }
    }
    static func old(_ file: URL) -> URL { file.deletingPathExtension().appendingPathExtension("old.jsonl") }
    static func finishWriting() { writing.sync {} }

    static var recent: String {
        finishWriting()
        return file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.split(separator: "\n").suffix(20).joined(separator: "\n") ?? ""
    }
}

/// What the user is told when something could not be kept.
func notSaved(_ what: String, _ problem: Error) -> String {
    var reason = problem as NSError
    while let inner = reason.userInfo[NSUnderlyingErrorKey] as? NSError { reason = inner }
    let isFull = (problem as? CocoaError)?.code == .fileWriteOutOfSpace || reason.domain == NSPOSIXErrorDomain && [ENOSPC, EDQUOT].contains(Int32(reason.code))
    let isDenied = [.fileWriteNoPermission, .fileWriteVolumeReadOnly].contains((problem as? CocoaError)?.code) || reason.domain == NSPOSIXErrorDomain && [EACCES, EPERM, EROFS].contains(Int32(reason.code))
    return "I couldn't save \(what)\(isFull ? ", because the disk is full" : isDenied ? ", because I'm not allowed to write there" : "")."
}
