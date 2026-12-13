import Foundation

public enum LabError: Error, LocalizedError, Equatable {
    case protocolViolation(String), timeout(String), disconnected(String), notReady, queueFull, cancelled, device(String, String)
    public var errorDescription: String? {
        switch self {
        case .protocolViolation(let s): return "协议错误：\(s)"
        case .timeout(let s): return "超时：\(s)"
        case .disconnected(let s): return "连接中断：\(s)"
        case .notReady: return "设备尚未就绪"
        case .queueFull: return "指令队列已满（最多 8 条）"
        case .cancelled: return "操作已取消"
        case .device(let code, let message): return "设备拒绝（\(code)）：\(message)"
        }
    }
}

public struct DeviceDescriptor: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let isMock: Bool
    public init(id: UUID, name: String, isMock: Bool = false) { self.id = id; self.name = name; self.isMock = isMock }
}
public enum ConnectionState: Equatable, Sendable {
    case idle, scanning, connecting, discovering, ready, reconnecting(Int), failed(String)
    public var label: String {
        switch self {
        case .idle: return "未连接"
        case .scanning: return "扫描中"
        case .connecting: return "连接中"
        case .discovering: return "发现服务 / 协议握手"
        case .ready: return "已就绪"
        case .reconnecting(let attempt): return "重连中（\(attempt)/3）"
        case .failed(let message): return "失败：\(message)"
        }
    }
}
public enum TransportAvailability: String, Sendable {
    case poweredOff, unauthorized, unsupported
    public var message: String {
        switch self {
        case .poweredOff: return "蓝牙已关闭，请在系统设置中开启蓝牙"
        case .unauthorized: return "蓝牙权限被拒绝，请在系统设置中允许 Pocket Lab 使用蓝牙"
        case .unsupported: return "此设备不支持所需的蓝牙功能"
        }
    }
}
public struct DeviceInfo: Equatable, Sendable {
    public let model: String
    public let firmware: String
    public let capabilities: [String]
    public let isMock: Bool
    public func supports(_ command: String) -> Bool { capabilities.contains(command) }
}
public struct LogEntry: Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let direction: String
    public let messageID: String?
    public let type: String
    public let message: String
    public let summary: String
    public let isFailure: Bool

    init(id: UUID, timestamp: Date, direction: String, messageID: String?, type: String, message: String,
         summary: String? = nil, isFailure: Bool = false) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.messageID = messageID
        self.type = type
        self.message = message
        self.summary = summary ?? message
        self.isFailure = isFailure || direction == "ERROR"
    }

    public var line: String { "\(timestamp.ISO8601Format()) [\(direction)] \(messageID ?? "-") \(type) \(message)" }
}
public struct IMUSample: Identifiable, Sendable {
    public let id: UUID
    public let sequence: UInt32
    public let deviceMilliseconds: UInt64
    public let receivedAt: Date
    public let receivedMonotonic: TimeInterval
    public let ax: Double
    public let ay: Double
    public let az: Double
    public let unit: String
}
public struct ButtonEvent: Identifiable, Sendable {
    public let id: UUID
    public let button: String
    public let sequence: UInt32
    public let deviceMilliseconds: UInt64
    public let receivedAt: Date
}
