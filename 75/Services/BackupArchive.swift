import CommonCrypto
import CryptoKit
import Foundation

/// A Steady backup: any number of files in one, optionally locked with a
/// password. It copies whole files, the database among them, rather than
/// listing what to save, so nothing the app learns to store can be left out.
///
/// Layout: `STEADYB1`, then a length and a plain JSON `Header`, then sealed or
/// plain chunks, each with its length in front. Joined up, the chunks are a
/// length and a JSON list of files, then the files themselves.
enum BackupArchive {
    struct Header: Codable, Equatable {
        var createdAt: Date
        var appVersion: String
        var schemaVersion: Int
        /// Set when there's a password.
        var salt: Data?
        var rounds: Int?
        var isLocked: Bool { salt != nil }
    }
    struct Entry: Codable, Equatable {
        var path: String
        var size: Int
    }
    enum Problem: LocalizedError, Equatable {
        case notABackup, wrongPassword, needsPassword, damaged, newer
        var errorDescription: String? {
            switch self {
            case .notABackup: "That isn't a Steady backup."
            case .wrongPassword: "That password doesn't open this backup."
            case .needsPassword: "This backup has a password."
            case .damaged: "This backup is damaged or incomplete, so nothing was changed."
            case .newer: "This backup is from a newer version of Steady. Update the app, then try again."
            }
        }
    }

    private static let magic = Data("STEADYB1".utf8)
    private static let chunkSize = 1 << 20
    static let rounds = 600_000

    // MARK: Writing

    /// `files` is each file's place in the backup and where it is now.
    static func write(_ files: [(path: String, url: URL)], header base: Header, password: String?, to out: URL,
                      rounds: Int = Self.rounds) throws {
        var header = base
        var key: SymmetricKey?
        if let password, !password.isEmpty {
            let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
            header.salt = salt
            header.rounds = rounds
            key = try Self.key(password, salt: salt, rounds: rounds)
        }
        let headerData = try JSONEncoder().encode(header)
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let handle = try FileHandle(forWritingTo: out)
        defer { try? handle.close() }
        try handle.write(contentsOf: magic + number(headerData.count) + headerData)

        var pending = Data(), index: UInt64 = 0
        func flush(last: Bool) throws {
            while pending.count >= chunkSize || last {
                let chunk = Data(pending.prefix(chunkSize))
                pending = Data(pending.dropFirst(chunk.count))
                let isLast = last && pending.isEmpty
                let body = try key.map { try seal(chunk, key: $0, index: index, last: isLast, header: headerData) } ?? chunk
                // Which chunk ends it is part of what's sealed, so one cut
                // short can't pass for whole.
                try handle.write(contentsOf: number(body.count) + Data([isLast ? 1 : 0]) + body)
                index += 1
                if isLast { return }
            }
        }

        let entries = try files.map { Entry(path: $0.path, size: try FileManager.default.attributesOfItem(atPath: $0.url.path)[.size] as? Int ?? 0) }
        let list = try JSONEncoder().encode(entries)
        pending = number(list.count) + list
        for (file, entry) in zip(files, entries) {
            let source = try FileHandle(forReadingFrom: file.url)
            defer { try? source.close() }
            var left = entry.size
            while left > 0 {
                guard let data = try source.read(upToCount: min(chunkSize, left)), !data.isEmpty else { throw Problem.damaged }
                left -= data.count
                pending += data
                if pending.count >= chunkSize { try flush(last: false) }
            }
        }
        try flush(last: true)
    }

    // MARK: Reading

    static func header(of url: URL) throws -> Header {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try readHeader(handle).header
    }

    /// Unpacks into an empty folder, and only counts once it's all there.
    @discardableResult
    static func read(_ url: URL, password: String?, into folder: URL) throws -> Header {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let (header, headerData) = try readHeader(handle)
        var key: SymmetricKey?
        if let salt = header.salt {
            guard let password, !password.isEmpty else { throw Problem.needsPassword }
            key = try Self.key(password, salt: salt, rounds: header.rounds ?? rounds)
        }

        var buffer = Data(), index: UInt64 = 0, finished = false
        func more() throws {
            guard !finished, let size = try readNumber(handle), size <= chunkSize + 64,
                  let flag = try handle.read(upToCount: 1), flag.count == 1 else { throw Problem.damaged }
            let body = size == 0 ? Data() : try handle.read(upToCount: size) ?? Data()
            guard body.count == size else { throw Problem.damaged }
            finished = flag[flag.startIndex] == 1
            if let key {
                do { buffer += try open(body, key: key, index: index, last: finished, header: headerData) } catch {
                    throw index == 0 ? Problem.wrongPassword : Problem.damaged
                }
            } else {
                buffer += body
            }
            index += 1
        }
        func take(_ n: Int) throws -> Data {
            while buffer.count < n { try more() }
            let out = Data(buffer.prefix(n))
            buffer = Data(buffer.dropFirst(n))
            return out
        }

        let listSize = Int(clamping: value(try take(8)))
        guard listSize < 64 << 20 else { throw Problem.damaged }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: try take(listSize)) else { throw Problem.damaged }
        for entry in entries {
            // A file from who knows where: nothing in it may land outside.
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            guard entry.size >= 0, !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw Problem.damaged }
            let to = folder.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: to.path, contents: nil) else { throw Problem.damaged }
            let file = try FileHandle(forWritingTo: to)
            defer { try? file.close() }
            var left = entry.size
            while left > 0 {
                let data = try take(min(left, chunkSize))
                try file.write(contentsOf: data)
                left -= data.count
            }
        }
        while !finished { try more() }
        guard buffer.isEmpty else { throw Problem.damaged }
        return header
    }

    private static func readHeader(_ handle: FileHandle) throws -> (header: Header, data: Data) {
        guard try handle.read(upToCount: magic.count) == magic else { throw Problem.notABackup }
        guard let size = try readNumber(handle), size < 1 << 16, let data = try handle.read(upToCount: size), data.count == size,
              let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Problem.damaged }
        return (header, data)
    }

    // MARK: Pieces

    private static func number(_ n: Int) -> Data { withUnsafeBytes(of: UInt64(n).littleEndian) { Data($0) } }
    private static func value(_ d: Data) -> UInt64 { d.reversed().reduce(0) { $0 << 8 | UInt64($1) } }
    private static func readNumber(_ handle: FileHandle) throws -> Int? {
        guard let d = try handle.read(upToCount: 8), d.count == 8 else { return nil }
        return Int(exactly: value(d))
    }

    /// Slow on purpose, so guessing passwords is too.
    private static func key(_ password: String, salt: Data, rounds: Int) throws -> SymmetricKey {
        guard (1...10_000_000).contains(rounds) else { throw Problem.damaged }
        var out = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &out, out.count)
        }
        guard status == kCCSuccess else { throw Problem.damaged }
        return SymmetricKey(data: out)
    }

    /// The nonce is the chunk's number. The key is new for every backup, so
    /// none repeats.
    private static func nonce(_ index: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(repeating: 0, count: 4) + withUnsafeBytes(of: index.littleEndian) { Data($0) })
    }
    private static func seal(_ d: Data, key: SymmetricKey, index: UInt64, last: Bool, header: Data) throws -> Data {
        let box = try ChaChaPoly.seal(d, using: key, nonce: nonce(index), authenticating: header + Data([last ? 1 : 0]))
        return box.ciphertext + box.tag
    }
    private static func open(_ d: Data, key: SymmetricKey, index: UInt64, last: Bool, header: Data) throws -> Data {
        guard d.count >= 16 else { throw Problem.damaged }
        let box = try ChaChaPoly.SealedBox(nonce: nonce(index), ciphertext: d.dropLast(16), tag: d.suffix(16))
        return try ChaChaPoly.open(box, using: key, authenticating: header + Data([last ? 1 : 0]))
    }
}
