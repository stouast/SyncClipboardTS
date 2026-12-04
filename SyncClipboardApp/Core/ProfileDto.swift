import Foundation

enum SyncProfileType: String, Codable {
    case text = "Text"
    case image = "Image"
    case file = "File"
    case group = "Group"
    case unknown = "Unknown"

    init(caseInsensitive raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "text": self = .text
        case "image": self = .image
        case "file": self = .file
        case "group": self = .group
        default: self = .unknown
        }
    }
}

/// 对齐 SyncClipboard v3.3+ 的标准 ProfileDto（camelCase JSON 序列化，大小写不敏感反序列化，兼容旧版 DTO）
struct ProfileDto: Codable, Equatable {
    var type: SyncProfileType
    var hash: String
    var text: String
    var hasData: Bool
    var dataName: String?
    var transferDataHash: String?
    var size: Int64?
    var syncedAt: String?

    init(
        type: SyncProfileType = .text,
        hash: String = "",
        text: String = "",
        hasData: Bool = false,
        dataName: String? = nil,
        transferDataHash: String? = nil,
        size: Int64? = nil,
        syncedAt: String? = nil
    ) {
        self.type = type
        self.hash = hash
        self.text = text
        self.hasData = hasData
        self.dataName = dataName
        self.transferDataHash = transferDataHash
        self.size = size
        self.syncedAt = syncedAt
    }

    enum CodingKeys: String, CodingKey {
        case type
        case hash
        case text
        case hasData
        case dataName
        case transferDataHash
        case size
        case syncedAt
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicKey.self)

        func decodeString(_ names: [String]) -> String? {
            for name in names {
                for key in container.allKeys where key.stringValue.caseInsensitiveCompare(name) == .orderedSame {
                    if let val = try? container.decodeIfPresent(String.self, forKey: key) {
                        return val
                    }
                }
            }
            return nil
        }

        func decodeBool(_ names: [String]) -> Bool? {
            for name in names {
                for key in container.allKeys where key.stringValue.caseInsensitiveCompare(name) == .orderedSame {
                    if let val = try? container.decodeIfPresent(Bool.self, forKey: key) {
                        return val
                    }
                }
            }
            return nil
        }

        func decodeInt64(_ names: [String]) -> Int64? {
            for name in names {
                for key in container.allKeys where key.stringValue.caseInsensitiveCompare(name) == .orderedSame {
                    if let val = try? container.decodeIfPresent(Int64.self, forKey: key) {
                        return val
                    }
                }
            }
            return nil
        }

        let rawType = decodeString(["type"]) ?? "Text"
        self.type = SyncProfileType(caseInsensitive: rawType)

        // 兼容 v3.1.1+ ProfileDto 与旧版 ClipboardProfileDTO (Type/Clipboard/File)
        if let legacyFile = decodeString(["file"]), decodeString(["dataName"]) == nil, decodeBool(["hasData"]) == nil {
            let legacyClipboard = decodeString(["clipboard"]) ?? ""
            if self.type == .text {
                self.text = legacyClipboard
                self.hash = CryptoHelper.sha256UpperHex(legacyClipboard)
                self.hasData = false
                self.dataName = nil
            } else {
                self.text = legacyFile
                self.hash = ""
                self.hasData = !legacyFile.isEmpty
                self.dataName = legacyFile.isEmpty ? nil : legacyFile
            }
            self.transferDataHash = nil
            self.size = nil
            self.syncedAt = nil
            return
        }

        self.text = decodeString(["text"]) ?? ""
        self.hasData = decodeBool(["hasData"]) ?? false
        self.dataName = decodeString(["dataName"])
        self.transferDataHash = decodeString(["transferDataHash"])
        self.size = decodeInt64(["size"])
        self.syncedAt = decodeString(["syncedAt"])

        let rawHash = decodeString(["hash"]) ?? ""
        if rawHash.isEmpty && self.type == .text && !self.hasData {
            self.hash = CryptoHelper.sha256UpperHex(self.text)
        } else {
            self.hash = rawHash.uppercased()
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type.rawValue, forKey: .type)
        try container.encode(hash, forKey: .hash)
        try container.encode(text, forKey: .text)
        try container.encode(hasData, forKey: .hasData)
        if let dataName = dataName {
            try container.encode(dataName, forKey: .dataName)
        } else {
            try container.encodeNil(forKey: .dataName)
        }
        try container.encodeIfPresent(transferDataHash, forKey: .transferDataHash)
        try container.encodeIfPresent(size, forKey: .size)
        try container.encodeIfPresent(syncedAt, forKey: .syncedAt)
    }

    /// 对齐 SyncClipboard Profile.Create 兼容规则：若 Type 为 File 且扩展名为常见图片格式，自动视为图片处理
    var effectiveIsImage: Bool {
        if type == .image { return true }
        if type == .file, let name = dataName?.lowercased() {
            let imageExts = [".png", ".apng", ".jpg", ".jpeg", ".gif", ".bmp", ".webp", ".heic"]
            return imageExts.contains { name.hasSuffix($0) }
        }
        return false
    }

    /// 唯一身份键（用于去重与防回环）
    var identityKey: String {
        let normalizedType = effectiveIsImage ? SyncProfileType.image.rawValue : type.rawValue
        if !hash.isEmpty {
            return "\(normalizedType.uppercased())-\(hash.uppercased())"
        }
        return "\(normalizedType.uppercased())-FALLBACK-\(dataName ?? "")-\(CryptoHelper.sha256UpperHex(text))"
    }

    static func iso8601Now() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}
