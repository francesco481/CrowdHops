import Foundation
import CryptoKit

struct CheckError: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw CheckError(reason: reason) }
}

func equal(_ actual: Data, _ expected: Data, _ field: String) throws {
    try require(actual == expected, "\(field) mismatch")
}

func hex(_ bytes: Data) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

func unhex(_ string: String) throws -> Data {
    let digits = Array(string.utf8)
    try require(digits.count % 2 == 0, "odd hex length")
    func nibble(_ digit: UInt8) throws -> UInt8 {
        switch digit {
        case 48...57: return digit - 48
        case 65...70: return digit - 55
        case 97...102: return digit - 87
        default: throw CheckError(reason: "invalid hex digit")
        }
    }

    var result = Data()
    for i in stride(from: 0, to: digits.count, by: 2) {
        result.append(try (nibble(digits[i]) << 4) | nibble(digits[i + 1]))
    }
    return result
}

func ascii(_ string: String) -> Data { Data(string.utf8) }

func be(_ value: UInt32, _ width: Int) -> Data {
    Data((0..<width).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
}

struct Reader {
    let data: Data
    private(set) var offset = 0

    init(_ data: Data) { self.data = data }

    mutating func read(_ count: Int) throws -> Data {
        try require(count <= data.count - offset, "truncated field")
        let start = data.startIndex + offset
        offset += count
        return Data(data[start..<(start + count)])
    }

    mutating func number(_ width: Int) throws -> UInt32 {
        try read(width).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    func end() throws { try require(offset == data.count, "trailing bytes") }
}

struct Frame {
    private var reader: Reader
    private var encoded = Data()

    init(_ packet: Data, _ type: UInt32) throws {
        reader = Reader(packet)
        let version = try number(1)
        let frameType = try number(1)
        try require(version == 1 && frameType == type, "invalid frame prefix")
    }

    mutating func number(_ width: Int) throws -> UInt32 {
        let field = try reader.number(width)
        encoded += be(field, width)
        return field
    }

    mutating func fieldHex(_ count: Int) throws -> String {
        let field = try reader.read(count)
        encoded += field
        return hex(field)
    }

    func verify(_ packet: Data) throws {
        try reader.end()
        try equal(encoded, packet, "re-encoded frame")
    }
}

struct Envelope {
    let type: UInt32
    let id: Data
    let gtag: Data
    let created: UInt32
    let ttl: UInt32
    let slot: Data
    let seq: UInt32
    let header: Data
    let ct: Data

    init(_ packet: Data) throws {
        var reader = Reader(packet)
        try require(reader.number(1) == 1, "invalid envelope version")
        type = try reader.number(1)
        try require(type == 1 || type == 2, "invalid envelope type")
        let flags = try reader.number(1)
        try require(flags == (type == 2 ? 1 : 0), "invalid envelope flags")
        id = try reader.read(16)
        gtag = try reader.read(8)
        created = try reader.number(4)
        ttl = try reader.number(2)
        slot = flags == 1 ? try reader.read(8) : Data()
        seq = flags == 1 ? try reader.number(4) : 0
        let ctLen = Int(try reader.number(2))
        try require(ctLen >= 88, "ciphertext too short")
        header = Data(packet.prefix(reader.offset))
        ct = try reader.read(ctLen)
        try reader.end()
    }
}

struct Vectors {
    private let entries: [String: String]

    init(path: String) throws {
        let input = try String(contentsOfFile: path, encoding: .utf8)
        var entries: [String: String] = [:]
        for rawLine in input.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            try require(pair.count == 2, "invalid vector line")
            let key = pair[0].trimmingCharacters(in: .whitespaces)
            try require(!key.isEmpty && entries[key] == nil, "empty or duplicate vector key")
            entries[key] = pair[1].trimmingCharacters(in: .whitespaces)
        }
        self.entries = entries
    }

    func value(_ name: String) throws -> String {
        guard let value = entries[name] else { throw CheckError(reason: "missing vector \(name)") }
        return value
    }

    func bytes(_ name: String) throws -> Data { try unhex(value(name)) }

    func number(_ name: String, max: UInt32 = .max) throws -> UInt32 {
        guard let result = UInt32(try value(name)), result <= max else {
            throw CheckError(reason: "\(name) out of range or invalid")
        }
        return result
    }

    func memberID() throws -> Data {
        Data(SHA256.hash(data: ascii("CHv1 member") + (try bytes("sender_sign_pub"))).prefix(8))
    }

    func derivedTag(_ label: String, day: UInt32, context: Data = Data()) throws -> Data {
        let key = SymmetricKey(data: try bytes("epoch_key"))
        let code = HMAC<SHA256>.authenticationCode(for: ascii(label) + context + be(day, 4), using: key)
        return Data(code.prefix(8))
    }

    func eventKey(_ id: Data) throws -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: try bytes("epoch_key")),
                               salt: id, info: ascii("CHv1 evt"), outputByteCount: 32)
    }

    func decrypt(_ envelope: Envelope) throws -> Data {
        let nonce = try AES.GCM.Nonce(data: Data(repeating: 0, count: 12))
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: envelope.ct.dropLast(16),
                                       tag: envelope.ct.suffix(16))
        return try AES.GCM.open(box, using: eventKey(envelope.id), authenticating: envelope.header)
    }

    func open(_ envelope: Envelope) throws -> Data {
        let plain = try decrypt(envelope)
        var reader = Reader(plain)
        let member = try reader.read(8)
        let signature = try reader.read(64)
        let body = try reader.read(plain.count - reader.offset)
        try equal(member, bytes("sender_member_id"), "plaintext member ID")
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: bytes("sender_sign_pub"))
        let signed = ascii("CHv1 sig") + envelope.header + member + body
        try require(key.isValidSignature(signature, for: signed), "invalid signature")
        return body
    }

    func seal() throws -> Data {
        let id = try bytes("seal_id")
        let body = try bytes("seal_text_utf8")
        let created = try number("seal_created")
        let ttl = try number("seal_ttl_min", max: 65535)
        try require(id.count == 16 && body.count <= 65535 - 88, "invalid seal ID or body length")
        let gtag = try derivedTag("CHv1 tag", day: created / 86400)
        let header = Data([1, 1, 0]) + id + gtag + be(created, 4)
            + be(ttl, 2) + be(UInt32(body.count + 88), 2)
        let member = try memberID()
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: bytes("sender_sign_seed"))
        let signature = try key.signature(for: ascii("CHv1 sig") + header + member + body)
        let nonce = try AES.GCM.Nonce(data: Data(repeating: 0, count: 12))
        let sealed = try AES.GCM.seal(member + signature + body, using: eventKey(id),
                                      nonce: nonce, authenticating: header)
        return header + sealed.ciphertext + sealed.tag
    }

    func dataFrames() throws {
        let message = try bytes("msg_envelope")
        let envelope = try Envelope(message)
        let expectedCount = (message.count + 127) / 128
        var chunks = [Data?](repeating: nil, count: expectedCount)
        for frameHex in try value("data_frames").split(separator: ",", omittingEmptySubsequences: false) {
            var reader = Reader(try unhex(frameHex.trimmingCharacters(in: .whitespaces)))
            try require(reader.number(2) == 0x0104, "invalid DATA prefix")
            try equal(reader.read(16), envelope.id, "DATA ID")
            let idx = Int(try reader.number(1))
            let count = Int(try reader.number(1))
            _ = try reader.number(1) // hops
            let total = Int(try reader.number(2))
            try require(total == message.count && count == expectedCount, "invalid DATA total or count")
            try require(idx < count && chunks[idx] == nil, "invalid or duplicate DATA index")
            chunks[idx] = try reader.read(min(128, total - idx * 128))
            try reader.end()
        }
        var assembled = Data()
        for chunk in chunks {
            guard let chunk else { throw CheckError(reason: "missing DATA chunk") }
            assembled += chunk
        }
        try equal(assembled, message, "reassembled DATA")
    }

    func hello() throws {
        let packet = try bytes("hello_frame")
        var frame = try Frame(packet, 1)
        var fields: [String] = []
        for (name, width) in [("verMin", 1), ("verMax", 1), ("caps", 2)] {
            fields.append("\(name)=\(try frame.number(width))")
        }
        fields.append("eph=\(try frame.fieldHex(8))")
        for (name, width) in [("mtu", 2), ("kbps", 2), ("battery", 1), ("storeFree", 1),
                              ("load", 1), ("contacts", 1), ("stableS", 2), ("role", 1)] {
            fields.append("\(name)=\(try frame.number(width))")
        }
        try frame.verify(packet)
        print("HELLO " + fields.joined(separator: " "))
    }

    func summary() throws {
        let packet = try bytes("summary_frame")
        var frame = try Frame(packet, 2)
        let flags = try frame.number(1)
        let nTags = try frame.number(1)
        var tags: [String] = []
        for _ in 0..<nTags { tags.append(try frame.fieldHex(8)) }
        let held = try frame.number(4)
        let k = try frame.number(1)
        let bloomLen = Int(try frame.number(2))
        let bloom = try frame.fieldHex(bloomLen)
        let nBuckets = try frame.number(1)
        var buckets: [String] = []
        for _ in 0..<nBuckets {
            buckets.append("(count=\(try frame.number(2)) fp=\(try frame.fieldHex(8)))")
        }
        try frame.verify(packet)
        print("SUMMARY flags=\(flags) nTags=\(nTags) tags=[\(tags.joined(separator: ", "))]"
              + " held=\(held) k=\(k) bloomLen=\(bloomLen) bloom=\(bloom)"
              + " nBuckets=\(nBuckets) buckets=[\(buckets.joined(separator: ", "))]")
    }

    func rejectTamper(header: Bool) throws {
        var packet = try bytes("msg_envelope")
        _ = try Envelope(packet)
        packet[header ? 20 : packet.count - 1] ^= 1
        let envelope = try Envelope(packet)
        do {
            _ = try decrypt(envelope)
        } catch CryptoKitError.authenticationFailure {
            return
        }
        throw CheckError(reason: "AES-GCM accepted modified packet")
    }
}

func run() -> Int32 {
    let args = CommandLine.arguments
    guard args.count == 3 else {
        print("FAIL input: expected <vectorsPath> <outPath>")
        return 1
    }
    let vectors: Vectors
    do {
        vectors = try Vectors(path: args[1])
    } catch {
        print("FAIL input: \(error.localizedDescription)")
        return 1
    }

    var failed = false
    func check(_ name: String, _ operation: () throws -> Void) {
        do {
            try operation()
            print("OK \(name)")
        } catch {
            failed = true
            print("FAIL \(name): \(error.localizedDescription)")
        }
    }

    check("member_id") { try equal(vectors.memberID(), vectors.bytes("sender_member_id"), "member ID") }
    check("gtag") {
        let tag = try vectors.derivedTag("CHv1 tag", day: vectors.number("day"))
        try equal(tag, vectors.bytes("msg_gtag"), "MSG gtag")
    }
    check("slot") {
        let day = try vectors.number("pos_created") / 86400
        let slot = try vectors.derivedTag("CHv1 slot", day: day, context: vectors.memberID())
        try equal(slot, vectors.bytes("pos_slot"), "POS slot")
    }
    check("msg_envelope") {
        let msg = try Envelope(vectors.bytes("msg_envelope"))
        try require(msg.type == 1, "expected MSG")
        try equal(vectors.open(msg), vectors.bytes("msg_text_utf8"), "MSG body")
        try equal(msg.gtag, vectors.bytes("msg_gtag"), "MSG gtag")
        try equal(msg.id, vectors.bytes("msg_id"), "MSG ID")
        try require(msg.created == vectors.number("created"), "MSG created mismatch")
        try require(msg.ttl == vectors.number("msg_ttl_min", max: 65535), "MSG TTL mismatch")
    }
    check("pos_envelope") {
        let pos = try Envelope(vectors.bytes("pos_envelope"))
        try require(pos.type == 2, "expected POS")
        let body = try vectors.open(pos)
        try require(body.count == 10, "invalid POS body length")
        try equal(body, vectors.bytes("pos_body"), "POS body")
        try equal(pos.slot, vectors.bytes("pos_slot"), "POS slot")
        try equal(pos.id, vectors.bytes("pos_id"), "POS ID")
        try require(pos.seq == vectors.number("pos_seq"), "POS sequence mismatch")
        try require(pos.created == vectors.number("pos_created"), "POS created mismatch")
        try equal(pos.gtag, vectors.derivedTag("CHv1 tag", day: pos.created / 86400), "POS gtag")
    }
    check("data_frames", vectors.dataFrames)
    check("hello_frame", vectors.hello)
    check("summary_frame", vectors.summary)
    check("tamper_header") { try vectors.rejectTamper(header: true) }
    check("tamper_ciphertext") { try vectors.rejectTamper(header: false) }
    check("seal_msg") {
        let packet = try vectors.seal()
        try equal(vectors.open(Envelope(packet)), vectors.bytes("seal_text_utf8"), "sealed MSG body")
        try ("sealed_envelope=" + hex(packet) + "\n").write(toFile: args[2], atomically: true, encoding: .utf8)
    }
    return failed ? 1 : 0
}

exit(run())
