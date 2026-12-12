import Foundation
import CryptoKit

@main
struct TransferProbe {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let payload = Data("{\"v\":1, \"synthetic\":true}\n".utf8)
        let manifest = Data([1, 0, 0, 0, 0, UInt8(payload.count)]) + Data(SHA256.hash(data: payload))
        func reply(_ source: Data, request: Data, corrupt: Bool = false) -> Data {
            let offset = request.dropFirst().prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            var fragment = Data(source.dropFirst(offset).prefix(15))
            if corrupt { fragment[0] ^= 1 }
            return Data([request[0] | 0x80]) + request.dropFirst().prefix(4) + fragment
        }
        func offer(_ transfer: Transfer) throws {
            for _ in 0..<3 {
                let request = try transfer.next()
                _ = try transfer.receive(reply(manifest, request: request))
            }
        }
        func prefix() throws {
            let transfer = Transfer(directory: folder)
            try offer(transfer)
            let request = try transfer.next()
            _ = try transfer.receive(reply(payload, request: request))
        }
        try prefix()
        let corrupt = Transfer(directory: folder)
        try offer(corrupt)
        let retry = try corrupt.next()
        precondition(retry[4] == 15)
        do {
            _ = try corrupt.receive(reply(payload, request: retry, corrupt: true))
            fatalError("accepted corrupt snapshot")
        } catch TransferError.integrity {}
        try prefix()
        let resumed = Transfer(directory: folder)
        try offer(resumed)
        let remaining = try resumed.next()
        precondition(remaining[4] == 15)
        _ = try resumed.receive(reply(payload, request: remaining))
        let verified = try resumed.next()
        precondition(verified == Data([3]))
        let reconnect = Transfer(directory: folder)
        try offer(reconnect)
        let confirmation = try reconnect.next()
        let finished = try reconnect.receive(Data([0x83]))
        precondition(confirmation == Data([3]) && finished)
        print("Resume, SHA-256, publication and repeated ACK passed.")
    }
}
