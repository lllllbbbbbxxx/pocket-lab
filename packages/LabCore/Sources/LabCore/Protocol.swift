import Foundation

public enum JSONValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    public var string: String? { if case .string(let v) = self { return v }; return nil }
    public var number: Double? { if case .number(let v) = self { return v }; return nil }
    public var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    public var array: [JSONValue]? { if case .array(let v) = self { return v }; return nil }
    public var object: [String: JSONValue]? { if case .object(let v) = self { return v }; return nil }
    public var integer: Int? {
        guard let n = number, n.isFinite, n.rounded() == n, n >= Double(Int.min), n < Double(Int.max) else { return nil }
        return Int(n)
    }
}
public struct WireError: Codable, Equatable, Sendable {
    public let code: String
    public let message: String
    public init(code: String, message: String) { self.code = code; self.message = message }
}
public struct WireMessage: Codable, Equatable, Sendable {
    public var v: Int = 1
    public var type: String
    public var id: String?
    public var command: String?
    public var ok: Bool?
    public var error: WireError?
    public var event: String?
    public var seq: UInt32?
    public var deviceMS: UInt64?
    public var payload: [String: JSONValue]
    enum CodingKeys: String, CodingKey { case v, type, id, command, ok, error, event, seq, payload; case deviceMS = "device_ms" }
    public init(type: String, id: String? = nil, command: String? = nil, ok: Bool? = nil, error: WireError? = nil,
                event: String? = nil, seq: UInt32? = nil, deviceMS: UInt64? = nil, payload: [String: JSONValue] = [:]) {
        self.type = type; self.id = id; self.command = command; self.ok = ok; self.error = error
        self.event = event; self.seq = seq; self.deviceMS = deviceMS; self.payload = payload
    }
    public func validate() throws {
        guard v == 1 else { throw LabError.protocolViolation("不支持的版本 \(v)") }
        func validID(_ value: String?) -> Bool {
            guard let value else { return false }
            return (1...64).contains(value.utf8.count) && value.utf8.allSatisfy { $0 >= 0x20 && $0 <= 0x7e }
        }
        switch type {
        case "request":
            guard validID(id), let command, !command.isEmpty else { throw LabError.protocolViolation("request 字段缺失") }
        case "response":
            guard validID(id), let ok, ok || error != nil else { throw LabError.protocolViolation("response 字段缺失") }
        case "event":
            guard let event, !event.isEmpty, seq != nil, deviceMS != nil else { throw LabError.protocolViolation("event 字段缺失") }
        default: throw LabError.protocolViolation("未知消息类型")
        }
    }
}
public enum FrameCodec {
    public static let maximumPayload = 1024
    public static func encode(_ message: WireMessage) throws -> Data {
        try message.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = try encoder.encode(message)
        guard (1...maximumPayload).contains(body.count) else { throw LabError.protocolViolation("消息长度超限") }
        var frame = Data([UInt8(body.count >> 8), UInt8(body.count & 255)])
        frame.append(body)
        return frame
    }
    public static func decode(_ body: Data) throws -> WireMessage {
        guard !body.isEmpty, body.count <= maximumPayload, String(data: body, encoding: .utf8) != nil else {
            throw LabError.protocolViolation("无效 UTF-8 或消息长度")
        }
        do {
            let message = try JSONDecoder().decode(WireMessage.self, from: body)
            try message.validate()
            return message
        } catch let e as LabError { throw e }
        catch { throw LabError.protocolViolation("无效 JSON / 消息字段：\(error.localizedDescription)") }
    }
}
/// 单一有界缓冲；逐字节处理意味着合并的多帧不会让缓冲超过 1026 bytes。
public struct FrameDecoder {
    private var bytes = Data()
    private var startedAt: TimeInterval?
    public var bufferedByteCount: Int { bytes.count }
    public init() {}
    public mutating func reset() { bytes.removeAll(keepingCapacity: true); startedAt = nil }
    public mutating func checkTimeout(now: TimeInterval) throws {
        if let startedAt, now - startedAt >= 2 { reset(); throw LabError.timeout("半帧超过 2 秒") }
    }
    public mutating func feed(_ data: Data, now: TimeInterval) throws -> [WireMessage] {
        do {
            try checkTimeout(now: now)
            var messages: [WireMessage] = []
            for byte in data {
                if bytes.isEmpty { startedAt = now }
                bytes.append(byte)
                guard bytes.count <= FrameCodec.maximumPayload + 2 else { throw LabError.protocolViolation("帧缓冲超限") }
                if bytes.count >= 2 {
                    let length = Int(bytes[bytes.startIndex]) * 256 + Int(bytes[bytes.startIndex + 1])
                    guard length > 0 && length <= FrameCodec.maximumPayload else { throw LabError.protocolViolation("非法帧长度 \(length)") }
                    if bytes.count == length + 2 {
                        messages.append(try FrameCodec.decode(Data(bytes.dropFirst(2))))
                        reset()
                    }
                }
            }
            return messages
        } catch { reset(); throw error }
    }
}
