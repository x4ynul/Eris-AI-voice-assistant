import CryptoKit
import Foundation

/// Seals private notes. The key is in the login keychain, kept there by Apple's `security` tool: this app is signed without a
/// developer account, so macOS would ask for the user's password after every update if the app itself had put it there.
/// It protects a copy of the disk or a backup, and against the AI. Another program that runs as the user could ask for the key as well.
enum Vault {
    struct Problem: Error {}
    private static let service = "app.eris.notes"
    static var key: SymmetricKey? // the checks bring their own, so they never touch the keychain

    /// `isFirst` if nothing is sealed yet. Otherwise a missing key is never replaced, because it may come back with a restored keychain.
    static func open(isFirst: Bool) throws -> SymmetricKey {
        if let key { return key }
        if let found = try find() { key = found; return found }
        guard isFirst else { throw Problem() }
        let new = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
        _ = try run(["-i"], input: "add-generic-password -a eris -s \(service) -l \"Eris private notes\" -w \(new)\n") // not as an argument, which other programs can see
        guard let kept = try find(), kept.withUnsafeBytes({ Data($0) }) == bytes(new) else { throw Problem() }
        key = kept
        return kept
    }

    private static func find() throws -> SymmetricKey? {
        let (status, text) = try run(["find-generic-password", "-a", "eris", "-s", service, "-w"])
        if status == 44 { return nil } // there is none
        guard status == 0, let data = bytes(text.trimmingCharacters(in: .whitespacesAndNewlines)), data.count == 32 else { throw Problem() }
        return SymmetricKey(data: data)
    }

    private static func bytes(_ hex: String) -> Data? {
        let digits = Array(hex)
        let bytes = stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...($0 + 1)]), radix: 16) }
        return digits.count % 2 == 0 && bytes.count * 2 == digits.count ? Data(bytes) : nil
    }

    private static func run(_ arguments: [String], input: String = "") throws -> (Int32, String) {
        let process = Process(), out = Pipe(), into = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        (process.standardOutput, process.standardInput, process.standardError) = (out, into, FileHandle.nullDevice)
        try process.run()
        into.fileHandleForWriting.write(Data(input.utf8))
        try? into.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// `place` is the note's key in the database, so that one sealed note can't be put in place of another.
    static func seal(_ data: Data, for place: String, isFirst: Bool) throws -> String {
        guard let sealed = try AES.GCM.seal(data, using: open(isFirst: isFirst), authenticating: Data(place.utf8)).combined else { throw Problem() }
        return sealed.base64EncodedString()
    }
    static func unseal(_ text: String, for place: String) throws -> Data {
        guard let data = Data(base64Encoded: text) else { throw Problem() }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: open(isFirst: false), authenticating: Data(place.utf8))
    }
}
