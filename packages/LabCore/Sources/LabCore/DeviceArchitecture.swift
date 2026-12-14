import Foundation

public enum CapabilityID: String, Hashable, Sendable { case display, buttons, acceleration, battery }
public enum DisplayColor: String, CaseIterable, Hashable, Codable, Sendable { case black, white, red, green, blue, yellow }
public enum TextEncoding: String, Sendable { case ascii, utf8 }
public enum DisplayRefreshMode: String, Sendable { case immediate, explicitRefresh }

public struct DisplayCapability: Sendable {
    public let width: Int
    public let height: Int
    public let tools: Set<DisplayTool>
    public let supportsClear: Bool
    public let textEncoding: TextEncoding
    public let supportedColors: Set<DisplayColor>
    public let maximumTextBytes: Int
    public let minimumRefreshInterval: TimeInterval
    public let refreshMode: DisplayRefreshMode
    public init(width: Int, height: Int, supportsClear: Bool, textEncoding: TextEncoding,
                supportedColors: Set<DisplayColor>, maximumTextBytes: Int,
                minimumRefreshInterval: TimeInterval, refreshMode: DisplayRefreshMode, tools: Set<DisplayTool> = []) {
        self.tools = tools
        self.width = width; self.height = height; self.supportsClear = supportsClear
        self.textEncoding = textEncoding; self.supportedColors = supportedColors
        self.maximumTextBytes = maximumTextBytes; self.minimumRefreshInterval = minimumRefreshInterval
        self.refreshMode = refreshMode
    }
}
public struct ButtonCapability: Sendable {
    public let names: [String]
    public init(names: [String]) { self.names = names }
}
public struct AccelerationCapability: Sendable {
    public let unit: String
    public let minimumHz: Int
    public let maximumHz: Int
    public let defaultHz: Int
    public init(unit: String, minimumHz: Int, maximumHz: Int, defaultHz: Int) {
        self.unit = unit; self.minimumHz = minimumHz; self.maximumHz = maximumHz; self.defaultHz = defaultHz
    }
}
public struct DeviceCapabilities: Sendable {
    public let display: DisplayCapability?
    public let buttons: ButtonCapability?
    public let acceleration: AccelerationCapability?
    public let battery: Bool
    public init(display: DisplayCapability? = nil, buttons: ButtonCapability? = nil,
                acceleration: AccelerationCapability? = nil, battery: Bool = false) {
        self.battery = battery
        self.display = display; self.buttons = buttons; self.acceleration = acceleration
    }
    public func supports(_ capability: CapabilityID) -> Bool {
        switch capability {
        case .display: return display != nil
        case .battery: return battery
        case .buttons: return buttons != nil
        case .acceleration: return acceleration != nil
        }
    }
}
public enum CapabilityOperation: Sendable {
    case displayText(text: String, color: DisplayColor)
    case display(DisplayAction)
    case clearDisplay
    case readBattery
    case observeButtons
    case startAcceleration(hz: Int)
    case stopAcceleration
}
public struct DeviceEventSource: Equatable, Sendable {
    public let deviceID: UUID
    public let generation: UInt64
    public let isMock: Bool
    public init(deviceID: UUID, generation: UInt64, isMock: Bool) {
        self.deviceID = deviceID; self.generation = generation; self.isMock = isMock
    }
}
public enum CapabilityEvent: Sendable {
    case buttonPressed(ButtonEvent)
    case acceleration(IMUSample)
    case displayRefreshed(text: String)
}
public struct SourcedDeviceEvent: Identifiable, Sendable {
    public let id: UUID
    public let source: DeviceEventSource
    public let receivedAt: Date
    public let event: CapabilityEvent
    public init(id: UUID = UUID(), source: DeviceEventSource, receivedAt: Date = Date(), event: CapabilityEvent) {
        self.id = id; self.source = source; self.receivedAt = receivedAt; self.event = event
    }
}
public enum DeviceAdapterUpdate {
    case event(SourcedDeviceEvent)
    case connectionChanged(state: ConnectionState, generation: UInt64)
}
public struct SourcedDeviceLog: Identifiable, Sendable {
    public let id: UUID
    public let source: DeviceEventSource
    public let entry: LogEntry
    public init(source: DeviceEventSource, entry: LogEntry) { id = entry.id; self.source = source; self.entry = entry }
}
public struct MotionSnapshot: Sendable {
    public let samples: [IMUSample]
    public let isStreaming: Bool
    public let targetHz: Int
    public let receivedCount: Int
    public let missingCount: Int
    public let duplicateOrOutOfOrderCount: Int
    public let elapsed: TimeInterval
    public let actualHz: Double
    public let interrupted: Bool
}
public enum DeviceDiagnosticAction: String, CaseIterable, Sendable { case ping, memory, pixel, line, rectangle, brightness }
public enum DeviceDiagnosticRequest: Sendable {
    case ping
    case memory
    case pixel(x: Int, y: Int, color: DisplayColor)
    case line(x: Int, y: Int, x2: Int, y2: Int, color: DisplayColor)
    case rectangle(x: Int, y: Int, width: Int, height: Int, color: DisplayColor, filled: Bool)
    case brightness(Int)
    public var action: DeviceDiagnosticAction {
        switch self {
        case .ping: return .ping
        case .memory: return .memory
        case .pixel: return .pixel
        case .line: return .line
        case .rectangle: return .rectangle
        case .brightness: return .brightness
        }
    }
}
public struct DeviceDiagnosticResult: Sendable {
    public let text: String
    public let values: [String: Double]
    public init(text: String, values: [String: Double] = [:]) { self.text = text; self.values = values }
}
public enum DeviceArchitectureError: Error, Equatable, LocalizedError {
    case unknownDevice(UUID), duplicateDevice(UUID), notConnected(UUID)
    case unsupportedCapability(CapabilityID), unsupportedOperation(String), invalidParameter(String)
    case deviceFailure(String), cancelled, busy, refreshThrottled
    public var errorDescription: String? {
        switch self {
        case .unknownDevice: return "找不到指定设备"
        case .duplicateDevice: return "此设备 ID 已注册，不能覆盖现有设备"
        case .notConnected: return "设备尚未就绪或连接已改变"
        case .unsupportedCapability(let capability): return "设备不支持此能力：\(capability.rawValue)"
        case .unsupportedOperation(let operation): return "设备不支持此操作：\(operation)"
        case .invalidParameter(let message): return "参数不符合设备限制：\(message)"
        case .deviceFailure(let message): return "设备执行失败：\(message)"
        case .cancelled: return "操作已取消"
        case .busy: return "设备正在执行上一项操作"
        case .refreshThrottled: return "刷新间隔太短，请稍后再试"
        }
    }
}
@MainActor public protocol DeviceAdapter: AnyObject {
    var descriptor: DeviceDescriptor { get }
    var state: ConnectionState { get }
    var generation: UInt64 { get }
    var capabilities: DeviceCapabilities { get }
    var events: [SourcedDeviceEvent] { get }
    var logs: [SourcedDeviceLog] { get }
    var motion: MotionSnapshot? { get }
    var batteryPercent: Int? { get }
    var buttonCount: Int { get }
    var lastError: String? { get }
    var lastPingMilliseconds: Double? { get }
    var canSimulateButtons: Bool { get }
    var diagnosticActions: [DeviceDiagnosticAction] { get }
    func connect() async throws
    func disconnect()
    func setForeground(_ foreground: Bool)
    func execute(_ operation: CapabilityOperation) async throws -> BlockOutput
    func simulateButton(_ name: String) throws
    func runDiagnostic(_ request: DeviceDiagnosticRequest) async throws -> DeviceDiagnosticResult
    func clearLogs()
    func exportLogs() -> String
    func subscribeUpdates(_ observer: @escaping @MainActor (DeviceAdapterUpdate) -> Void) throws -> UUID
    func unsubscribeUpdates(_ token: UUID)
}

public extension DeviceAdapter {
    var batteryPercent: Int? { nil }
}

/// Synchronous delivery is separate from the bounded UI history: a burst cannot
/// disappear through Observation coalescing. Callers update history before publishing.
@MainActor final class AdapterUpdateObservers {
    private var observers: [UUID: @MainActor (DeviceAdapterUpdate) -> Void] = [:]
    func subscribe(_ observer: @escaping @MainActor (DeviceAdapterUpdate) -> Void) throws -> UUID {
        guard observers.count < 8 else { throw DeviceArchitectureError.busy }
        let token = UUID(); observers[token] = observer; return token
    }
    func unsubscribe(_ token: UUID) { observers[token] = nil }
    func publish(_ update: DeviceAdapterUpdate) {
        // A callback can stop a creation and remove itself during delivery.
        for observer in Array(observers.values) { observer(update) }
    }
}

/// Both BlockExecutor and public adapter entry points use these capability rules.
/// No rule identifies a model name; each adapter describes what its backend supports.
@MainActor enum CapabilityValidation {
    static func validate(_ operation: CapabilityOperation, adapter: any DeviceAdapter) throws {
        guard adapter.state == .ready else { throw DeviceArchitectureError.notConnected(adapter.descriptor.id) }
        let caps = adapter.capabilities
        switch operation {
        case .displayText(let text, let color):
            guard let display = caps.display else { throw DeviceArchitectureError.unsupportedCapability(.display) }
            guard !text.isEmpty, text.utf8.count <= display.maximumTextBytes else {
                throw DeviceArchitectureError.invalidParameter("文字需为 1…\(display.maximumTextBytes) 字节")
            }
            if display.textEncoding == .ascii,
               !text.utf8.allSatisfy({ $0 == 10 || (32...126).contains($0) }) {
                throw DeviceArchitectureError.invalidParameter("此设备只支持可打印 ASCII 和换行")
            }
            guard display.supportedColors.contains(color) else {
                throw DeviceArchitectureError.invalidParameter("不支持颜色 \(color.rawValue)")
            }
        case .display(let action):
            guard let display = caps.display else { throw DeviceArchitectureError.unsupportedCapability(.display) }
            try action.validate(on: display)
        case .clearDisplay:
            guard let display = caps.display else { throw DeviceArchitectureError.unsupportedCapability(.display) }
            guard display.supportsClear else { throw DeviceArchitectureError.unsupportedOperation("clearDisplay") }
        case .readBattery:
            guard caps.battery else { throw DeviceArchitectureError.unsupportedCapability(.battery) }
        case .observeButtons:
            guard caps.buttons != nil else { throw DeviceArchitectureError.unsupportedCapability(.buttons) }
        case .startAcceleration(let hz):
            guard let acceleration = caps.acceleration else { throw DeviceArchitectureError.unsupportedCapability(.acceleration) }
            guard (acceleration.minimumHz...acceleration.maximumHz).contains(hz) else {
                throw DeviceArchitectureError.invalidParameter("采样率需为 \(acceleration.minimumHz)…\(acceleration.maximumHz) Hz")
            }
        case .stopAcceleration:
            guard caps.acceleration != nil else { throw DeviceArchitectureError.unsupportedCapability(.acceleration) }
        }
    }
    static func checkCancellation() throws {
        if Task.isCancelled { throw DeviceArchitectureError.cancelled }
    }
}
