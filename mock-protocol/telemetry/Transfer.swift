import Foundation
import CryptoKit

enum TransferError: Error { case frame, manifest, integrity, storage, state }

final class Transfer {
    private let directory: URL
    private var manifest = Data()
    private var digest = Data()
    private var size = 0
    private var offset = 0
    private var partial: URL?
    private var target: URL?
    private var file: FileHandle?
    private var request: UInt8 = 1
    private var maximum = 0
    private(set) var receivedBytes = 0
    private(set) var sentBytes = 0

    init(directory: URL) { self.directory = directory }
    deinit { try? file?.close() }

    func next() throws -> Data {
        if request == 3 {
            sentBytes += 1
            return Data([3])
        }
        let position = request == 1 ? manifest.count : offset
        maximum = min(512, (request == 1 ? 38 : size) - position)
        guard maximum > 0 else { throw TransferError.state }
        sentBytes += 7
        return Data([request, UInt8(truncatingIfNeeded: position >> 24),
                     UInt8(truncatingIfNeeded: position >> 16),
                     UInt8(truncatingIfNeeded: position >> 8),
                     UInt8(truncatingIfNeeded: position), UInt8(maximum >> 8),
                     UInt8(truncatingIfNeeded: maximum)])
    }

    private func number(_ bytes: Data.SubSequence) -> Int {
        bytes.reduce(0) { ($0 << 8) | Int($1) }
    }

    // True only when the peripheral acknowledges publication.
    func receive(_ frame: Data) throws -> Bool {
        receivedBytes += frame.count
        if request == 3 {
            guard frame == Data([0x83]) else { throw TransferError.frame }
            return true
        }
        let position = request == 1 ? manifest.count : offset
        guard frame.count > 5, frame.count <= 5 + maximum,
              frame.first == request | 0x80,
              number(frame.dropFirst().prefix(4)) == position else { throw TransferError.frame }
        let payload = Data(frame.dropFirst(5))
        if request == 1 {
            manifest.append(payload)
            if manifest.count == 38 { try prepare() }
        } else {
            guard let file else { throw TransferError.storage }
            try file.write(contentsOf: payload)
            try file.synchronize()
            offset += payload.count
            if offset == size { try publish() }
        }
        return false
    }

    private func matches(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard try handle.seekToEnd() == UInt64(size) else { return false }
        try handle.seek(toOffset: 0)
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty { hash.update(data: chunk) }
        return Data(hash.finalize()) == digest
    }

    private func prepare() throws {
        size = number(manifest.dropFirst(2).prefix(4))
        guard manifest.prefix(2) == Data([1, 0]), size <= 16 * 1024 * 1024 else {
            throw TransferError.manifest
        }
        digest = Data(manifest.suffix(32))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent(name + ".part")
        let finished = directory.appendingPathComponent(name + ".jsonl")
        partial = staged
        target = finished
        if fm.fileExists(atPath: finished.path), try matches(finished) {
            request = 3
            return
        }
        if !fm.fileExists(atPath: staged.path) {
            guard fm.createFile(atPath: staged.path, contents: nil, attributes: [.posixPermissions: 0o600])
            else { throw TransferError.storage }
        }
        let handle = try FileHandle(forWritingTo: staged)
        file = handle
        let end = try handle.seekToEnd()
        if end > UInt64(size) {
            try handle.truncate(atOffset: 0)
            try handle.seek(toOffset: 0)
        } else {
            offset = Int(end)
        }
        request = 2
        if offset == size { try publish() }
    }

    private func publish() throws {
        guard let partial, let target else { throw TransferError.storage }
        try file?.synchronize()
        try file?.close()
        file = nil
        let fm = FileManager.default
        guard try matches(partial) else {
            try fm.removeItem(at: partial)
            throw TransferError.integrity
        }
        guard rename(partial.path, target.path) == 0 else { throw TransferError.storage }
        request = 3
    }
}
