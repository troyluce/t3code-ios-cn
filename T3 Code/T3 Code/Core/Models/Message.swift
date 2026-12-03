import Foundation

enum MessageRole: String, Codable, Sendable {
    case user, assistant, system
}

struct ChatImageAttachment: Codable, Hashable, Sendable, Identifiable {
    var id: String
    let type: String
    let name: String
    let mimeType: String
    let sizeBytes: Int
    /// Inline image as `data:image/...;base64,...` when the server echoes upload content.
    let dataUrl: String?
    /// Remote asset URL when the server stores images separately.
    let url: String?

    var isFileAttachment: Bool {
        type == "file" || !mimeType.lowercased().hasPrefix("image/")
    }

    var formattedSize: String {
        if sizeBytes >= 1_048_576 {
            return String(format: "%.1f MB", Double(sizeBytes) / 1_048_576.0)
        }
        if sizeBytes >= 1024 {
            return String(format: "%.0f KB", Double(sizeBytes) / 1024.0)
        }
        return "\(sizeBytes) B"
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, name, mimeType, sizeBytes, dataUrl, dataURL, url
    }

    init(id: String,
         type: String = "image",
         name: String = "",
         mimeType: String = "image/jpeg",
         sizeBytes: Int = 0,
         dataUrl: String? = nil,
         url: String? = nil) {
        self.id = id
        self.type = type
        self.name = name
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.dataUrl = dataUrl
        self.url = url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "image"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        mimeType = try c.decodeIfPresent(String.self, forKey: .mimeType) ?? "image/jpeg"
        sizeBytes = try c.decodeIfPresent(Int.self, forKey: .sizeBytes) ?? 0
        dataUrl = try c.decodeIfPresent(String.self, forKey: .dataUrl)
            ?? c.decodeIfPresent(String.self, forKey: .dataURL)
        url = try c.decodeIfPresent(String.self, forKey: .url)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(type, forKey: .type)
        try c.encode(name, forKey: .name)
        try c.encode(mimeType, forKey: .mimeType)
        try c.encode(sizeBytes, forKey: .sizeBytes)
        try c.encodeIfPresent(dataUrl, forKey: .dataUrl)
        try c.encodeIfPresent(url, forKey: .url)
    }
}

extension ChatImageAttachment {
    /// Decodes attachment objects from JSON-RPC / WebSocket payloads (looser than `Codable` snapshots).
    init?(dictionary: [String: Any]) {
        let id = (dictionary["id"] as? String) ?? UUID().uuidString
        let type = (dictionary["type"] as? String) ?? "image"
        let name = (dictionary["name"] as? String) ?? ""
        let mimeType = (dictionary["mimeType"] as? String) ?? (type == "file" ? "application/octet-stream" : "image/jpeg")
        let sizeBytes: Int
        if let i = dictionary["sizeBytes"] as? Int {
            sizeBytes = i
        } else if let n = dictionary["sizeBytes"] as? NSNumber {
            sizeBytes = n.intValue
        } else {
            sizeBytes = 0
        }
        let dataUrl = (dictionary["dataUrl"] as? String) ?? (dictionary["dataURL"] as? String)
        let url = dictionary["url"] as? String
        self.init(id: id, type: type, name: name, mimeType: mimeType, sizeBytes: sizeBytes, dataUrl: dataUrl, url: url)
    }
}

struct Message: Codable, Hashable, Sendable, Identifiable {
    let id: MessageID
    let role: MessageRole
    var text: String
    var attachments: [ChatImageAttachment]?
    let turnId: TurnID?
    var streaming: Bool
    let createdAt: Date
    var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, role, text, attachments, turnId, streaming, createdAt, updatedAt
    }

    init(id: MessageID, role: MessageRole, text: String,
         attachments: [ChatImageAttachment]? = nil, turnId: TurnID? = nil,
         streaming: Bool = false, createdAt: Date = Date(),
         updatedAt: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.attachments = attachments
        self.turnId = turnId
        self.streaming = streaming
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(MessageID.self, forKey: .id)
        role = try c.decode(MessageRole.self, forKey: .role)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        attachments = try c.decodeIfPresent([ChatImageAttachment].self, forKey: .attachments)
        turnId = try c.decodeIfPresent(TurnID.self, forKey: .turnId)
        streaming = try c.decode(Bool.self, forKey: .streaming)
        createdAt = try ISO8601Decoder.decodeDate(c, key: .createdAt)
        updatedAt = try ISO8601Decoder.decodeDate(c, key: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(role, forKey: .role)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(attachments, forKey: .attachments)
        try c.encodeIfPresent(turnId, forKey: .turnId)
        try c.encode(streaming, forKey: .streaming)
        try c.encode(ISO8601Decoder.formatter.string(from: createdAt), forKey: .createdAt)
        try c.encode(ISO8601Decoder.formatter.string(from: updatedAt), forKey: .updatedAt)
    }
    init?(dictionary: [String: Any]) {
        guard let idRaw = (dictionary["id"] as? String) ?? (dictionary["messageId"] as? String),
              let roleRaw = dictionary["role"] as? String,
              let role = MessageRole(rawValue: roleRaw) else {
            return nil
        }
        let text = (dictionary["text"] as? String) ?? ""
        let rawAtts = dictionary["attachments"] as? [[String: Any]]
        let parsedAtts = rawAtts?.compactMap { ChatImageAttachment(dictionary: $0) }
        let attachments = (parsedAtts?.isEmpty == false) ? parsedAtts : nil
        let turnId = ((dictionary["turnId"] as? String) ?? (dictionary["runId"] as? String)).map(TurnID.init(rawValue:))
        let streaming = (dictionary["streaming"] as? Bool) ?? false
        let createdAt = (dictionary["createdAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date()
        let updatedAt = (dictionary["updatedAt"] as? String).flatMap(ISO8601Decoder.parse) ?? createdAt
        self.init(
            id: MessageID(rawValue: idRaw),
            role: role,
            text: text,
            attachments: attachments,
            turnId: turnId,
            streaming: streaming,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

nonisolated enum ISO8601Decoder {
    private static let fallbackLock = NSLock()

    nonisolated(unsafe) static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    nonisolated(unsafe) static let formatterNoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func decodeDate<K: CodingKey>(_ container: KeyedDecodingContainer<K>,
                                         key: K) throws -> Date {
        let raw = try container.decode(String.self, forKey: key)
        return parse(raw) ?? Date()
    }

    /// Lock-free O(1) parser for standard UTC ISO-8601 timestamps (`YYYY-MM-DDTHH:MM:SS(.sss)?Z`),
    /// falling back to a lock-protected `ISO8601DateFormatter` for timezone offsets.
    static func parse(_ raw: String) -> Date? {
        if let fast = parseFastUTC(raw) {
            return fast
        }
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        if let d = formatter.date(from: raw) { return d }
        return formatterNoFraction.date(from: raw)
    }

    private static func parseFastUTC(_ raw: String) -> Date? {
        let bytes = Array(raw.utf8)
        let count = bytes.count
        guard count >= 20,
              bytes[4] == 45, bytes[7] == 45,
              (bytes[10] == 84 || bytes[10] == 116 || bytes[10] == 32),
              bytes[13] == 58, bytes[16] == 58,
              (bytes[count - 1] == 90 || bytes[count - 1] == 122) else {
            return nil
        }

        func digit(_ idx: Int) -> Int? {
            let b = bytes[idx]
            guard b >= 48 && b <= 57 else { return nil }
            return Int(b - 48)
        }

        guard let y0 = digit(0), let y1 = digit(1), let y2 = digit(2), let y3 = digit(3),
              let m0 = digit(5), let m1 = digit(6),
              let d0 = digit(8), let d1 = digit(9),
              let h0 = digit(11), let h1 = digit(12),
              let mi0 = digit(14), let mi1 = digit(15),
              let s0 = digit(17), let s1 = digit(18) else {
            return nil
        }

        let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
        let month = m0 * 10 + m1
        let day = d0 * 10 + d1
        let hour = h0 * 10 + h1
        let minute = mi0 * 10 + mi1
        let second = s0 * 10 + s1

        guard (1...12).contains(month),
              (1...31).contains(day),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...60).contains(second) else {
            return nil
        }

        var fraction: Double = 0
        if count > 20 {
            guard bytes[19] == 46 else { return nil } // '.'
            var scale = 0.1
            for i in 20..<(count - 1) {
                guard let dig = digit(i) else { return nil }
                fraction += Double(dig) * scale
                scale *= 0.1
            }
        }

        // Howard Hinnant's civil-to-days algorithm relative to Unix epoch (1970-01-01)
        let adjYear = year - (month <= 2 ? 1 : 0)
        let era = (adjYear >= 0 ? adjYear : adjYear - 399) / 400
        let yoe = adjYear - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468

        let totalSeconds = Double(days) * 86400.0 + Double(hour * 3600 + minute * 60 + second) + fraction
        return Date(timeIntervalSince1970: totalSeconds)
    }
}
