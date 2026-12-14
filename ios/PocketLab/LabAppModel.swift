import Foundation
import Observation
import LabCore

/// App 的组装入口：发现器只负责找设备，每个已注册目标独占自己的 Adapter 和连接。
@Observable @MainActor
final class LabAppModel {
    enum DiscoveryMode { case bluetooth, mock }

    let registry: DeviceRegistry
    let executor: BlockExecutor
    let creationRunner: CreationRunner
    let creationLibrary: CreationLibrary?
    let creationLibraryError: String?
    private(set) var selectedDeviceID: UUID? {
        didSet {
            guard oldValue != selectedDeviceID else { return }
            selectionRevision &+= 1
            creationRunner.targetDidChange(to: selectedDeviceID)
        }
    }
    private(set) var selectionRevision: UInt64 = 0
    private(set) var isForeground = true
    private(set) var discoveryMode: DiscoveryMode?
    private(set) var discoveryState: ConnectionState = .idle
    private var advertisedDevices: [DeviceDescriptor] = []
    private var systemDevices: [DeviceDescriptor] = []
    var systemDeviceIDs: Set<UUID> { Set(systemDevices.map(\.id)) }
    var discoveredDevices: [DeviceDescriptor] {
        let linked = systemDeviceIDs
        return systemDevices + advertisedDevices.filter { !linked.contains($0.id) }
    }
    private(set) var scanHint: String?
    private(set) var recentDevice: DeviceDescriptor?
    private let recentDeviceURL: URL
    private let makeBluetooth: @MainActor () -> any BluetoothTransport
    private(set) var discoveryError: String?
    private(set) var connectionErrors: [UUID: String] = [:]

    @ObservationIgnored private(set) var simulatedShakes: [UUID: () -> Void] = [:]
    @ObservationIgnored private var scanner: (any LabTransport)?
    @ObservationIgnored private var scanToken = UUID()
    @ObservationIgnored private var scanTimeout: Task<Void, Never>?
    @ObservationIgnored private var connecting: [UUID: (token: UUID, task: Task<Void, Never>)] = [:]

    var devices: [any DeviceAdapter] { registry.devices }
    var selectedDevice: (any DeviceAdapter)? {
        guard let selectedDeviceID else { return nil }
        return try? registry.adapter(for: selectedDeviceID)
    }
    var discoveryName: String {
        switch discoveryMode {
        case .bluetooth: return "真实蓝牙设备"
        case .mock: return "模拟 StickS3"
        case nil: return "尚未选择"
        }
    }

    init(recentDeviceURL: URL = URL.cachesDirectory.appendingPathComponent("PocketLab-recent-ble"),
         makeBluetooth: @escaping @MainActor () -> any BluetoothTransport = { CoreBluetoothTransport() }) {
        self.recentDeviceURL = recentDeviceURL
        self.makeBluetooth = makeBluetooth
        if let text = try? String(contentsOf: recentDeviceURL, encoding: .utf8),
           let id = UUID(uuidString: text) {
            recentDevice = DeviceDescriptor(id: id, name: "Pocket Lab StickS3")
        }
        let registry = DeviceRegistry()
        self.registry = registry
        executor = BlockExecutor(registry: registry)
        creationRunner = CreationRunner(registry: registry, executor: executor)
        do {
            let fileURL = URL.applicationSupportDirectory.appendingPathComponent("PocketLab/creations.json")
            creationLibrary = try CreationLibrary(fileURL: fileURL)
            creationLibraryError = nil
        } catch {
            creationLibrary = nil
            creationLibraryError = "作品库读取失败：\(error.localizedDescription)。原文件未被覆盖。"
        }
        if ProcessInfo.processInfo.arguments.contains("--mock") { chooseMock() }
    }

    deinit { scanTimeout?.cancel() }

    func chooseMock() { chooseDiscovery(.mock) }
    func chooseBluetooth() { chooseDiscovery(.bluetooth) }

    private func chooseDiscovery(_ mode: DiscoveryMode) {
        stopScan()
        discoveryMode = mode
        resetResults()
    }

    private func resetResults() {
        advertisedDevices = []
        systemDevices = []
        discoveryError = nil
        scanHint = nil
    }

    func scan() {
        guard isForeground, let mode = discoveryMode else { return }
        stopScan()
        resetResults()
        let token = UUID()
        scanToken = token
        let transport: any LabTransport
        if mode == .bluetooth {
            let bluetooth = makeBluetooth()
            bluetooth.onSystemDevices = { [weak self] snapshot in
                guard let self, self.scanToken == token else { return }
                var seen = Set<UUID>()
                self.systemDevices = snapshot.filter { !$0.isMock && seen.insert($0.id).inserted }
            }
            transport = bluetooth
        } else {
            transport = MockTransport()
        }
        scanner = transport
        transport.onEvent = { [weak self] event in
            guard let self, self.scanToken == token else { return }
            switch event {
            case .discovered(let descriptor):
                if descriptor.isMock == (mode == .mock),
                   !self.advertisedDevices.contains(where: { $0.id == descriptor.id }) {
                    self.advertisedDevices.append(descriptor)
                }
            case .unavailable(let reason):
                self.stopScan()
                self.resetResults()
                self.discoveryError = reason.message
                self.discoveryState = .failed(reason.message)
            case .failed(let message, _):
                self.stopScan()
                self.resetResults()
                self.discoveryError = message
                self.discoveryState = .failed(message)
            default: break
            }
        }
        discoveryState = .scanning
        scanTimeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, self.scanToken == token else { return }
            self.stopScan()
            if mode == .bluetooth && self.discoveredDevices.isEmpty {
                self.scanHint = "10 秒内没找到设备。请确认设备已开机，断开其他手机或蓝牙工具的连接后再扫描。"
            }
        }
        transport.startScan()
    }

    func stopScan() {
        scanToken = UUID()
        scanTimeout?.cancel()
        scanTimeout = nil
        (scanner as? any BluetoothTransport)?.onSystemDevices = nil
        scanner?.onEvent = nil
        scanner?.stopScan()
        scanner?.disconnect()
        scanner = nil
        discoveryState = .idle
    }

    func finishDiscovery() {
        stopScan()
        resetResults()
        discoveryMode = nil
    }

    func connectDiscovered(_ descriptor: DeviceDescriptor) {
        guard isForeground else { return }
        finishDiscovery()
        do {
            let adapter: any DeviceAdapter
            if let existing = try? registry.adapter(for: descriptor.id) {
                guard existing.descriptor.isMock == descriptor.isMock else {
                    discoveryError = "设备身份冲突，请重新扫描"
                    return
                }
                adapter = existing
            } else if descriptor.isMock {
                let transport = MockTransport(automaticallyGenerateIMU: true)
                transport.capabilities.append("device.battery")
                transport.batteryReading = .number(76)
                if ProcessInfo.processInfo.arguments.contains("--mock-timeout") {
                    transport.droppedCommands = ["display.text"]
                }
                adapter = StickS3Adapter(descriptor: descriptor, transport: transport,
                                         simulateButton: { transport.emitButton($0) })
                try registry.register(adapter)
                simulatedShakes[descriptor.id] = { [weak transport] in
                    // Send samples through the same framing and threshold path as a physical shake.
                    transport?.emitIMU(ax: 0, ay: 0, az: 1)
                    transport?.emitIMU(ax: 0, ay: 0, az: 3.2)
                }
            } else {
                adapter = StickS3Adapter(descriptor: descriptor, transport: makeBluetooth())
                try registry.register(adapter)
            }
            selectedDeviceID = adapter.descriptor.id
            connectTarget(adapter.descriptor.id)
        } catch { discoveryError = error.localizedDescription }
    }

    func addMockEInk() {
        finishDiscovery()
        let count = devices.filter { $0.descriptor.name.hasPrefix("Mock E-Ink") }.count
        let descriptor = DeviceDescriptor(id: UUID(), name: count == 0 ? "Mock E-Ink" : "Mock E-Ink \(count + 1)", isMock: true)
        let adapter = MockEInkAdapter(descriptor: descriptor, backend: MockEInkDevice())
        do {
            try registry.register(adapter)
            selectedDeviceID = descriptor.id
            connectTarget(descriptor.id)
        } catch { discoveryError = error.localizedDescription }
    }

    /// 切换操作目标只选择 UUID，不断开其他已注册设备，也不搬运历史状态。
    func selectDevice(_ id: UUID) {
        guard (try? registry.adapter(for: id)) != nil else { return }
        selectedDeviceID = id
    }

    func connectTarget(_ id: UUID) {
        guard isForeground, let adapter = try? registry.adapter(for: id), connecting[id] == nil else { return }
        switch adapter.state {
        case .idle, .failed: break
        default: return
        }
        connectionErrors[id] = nil
        let token = UUID()
        let task = Task { @MainActor [weak self, adapter] in
            defer {
                if self?.connecting[id]?.token == token { self?.connecting[id] = nil }
            }
            do {
                try await adapter.connect()
                guard let self, !Task.isCancelled, self.connecting[id]?.token == token,
                      self.isForeground, adapter.state == .ready, !adapter.descriptor.isMock else { return }
                self.recentDevice = adapter.descriptor
                // A local shortcut only. Neither session state nor capabilities survive launch.
                try? id.uuidString.write(to: self.recentDeviceURL, atomically: true, encoding: .utf8)
            } catch {
                if !Task.isCancelled, self?.connecting[id]?.token == token {
                    self?.connectionErrors[id] = error.localizedDescription
                }
            }
        }
        connecting[id] = (token, task)
    }

    func disconnectTarget(_ id: UUID) {
        if creationRunner.definition?.targetID == id {
            creationRunner.stop(reason: .connectionChanged)
        }
        connecting[id]?.task.cancel()
        connecting[id] = nil
        (try? registry.adapter(for: id))?.disconnect()
        connectionErrors[id] = nil
    }

    func setForeground(_ foreground: Bool) {
        isForeground = foreground
        creationRunner.setForeground(foreground)
        if !foreground {
            stopScan()
            resetResults()
            for attempt in connecting.values { attempt.task.cancel() }
            connecting.removeAll()
        }
        for adapter in devices { adapter.setForeground(foreground) }
    }
}
