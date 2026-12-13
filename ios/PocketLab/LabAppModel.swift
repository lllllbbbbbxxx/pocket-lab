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
    private(set) var discoveredDevices: [DeviceDescriptor] = []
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

    init() {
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
        discoveredDevices = []
        discoveryError = nil
    }

    func scan() {
        guard let mode = discoveryMode else { return }
        stopScan()
        discoveredDevices = []
        discoveryError = nil
        let token = UUID()
        scanToken = token
        let transport: any LabTransport = mode == .mock ? MockTransport() : CoreBluetoothTransport()
        scanner = transport
        transport.onEvent = { [weak self] event in
            guard let self, self.scanToken == token else { return }
            switch event {
            case .discovered(let descriptor):
                if !self.discoveredDevices.contains(where: { $0.id == descriptor.id }) {
                    self.discoveredDevices.append(descriptor)
                }
            case .unavailable(let reason):
                self.stopScan()
                self.discoveryError = reason.message
                self.discoveryState = .failed(reason.message)
            case .failed(let message, _):
                self.stopScan()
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
        }
        transport.startScan()
    }

    func stopScan() {
        scanToken = UUID()
        scanTimeout?.cancel()
        scanTimeout = nil
        scanner?.onEvent = nil
        scanner?.stopScan()
        scanner?.disconnect()
        scanner = nil
        discoveryState = .idle
    }

    func finishDiscovery() {
        stopScan()
        discoveredDevices = []
        discoveryMode = nil
        discoveryError = nil
    }

    func connectDiscovered(_ descriptor: DeviceDescriptor) {
        finishDiscovery()
        do {
            let adapter: any DeviceAdapter
            if let existing = try? registry.adapter(for: descriptor.id) {
                adapter = existing
            } else if descriptor.isMock {
                let transport = MockTransport(automaticallyGenerateIMU: true)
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
                adapter = StickS3Adapter(descriptor: descriptor, transport: CoreBluetoothTransport())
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
        guard let adapter = try? registry.adapter(for: id), connecting[id] == nil,
              adapter.state != .ready else { return }
        connectionErrors[id] = nil
        let token = UUID()
        let task = Task { @MainActor [weak self, adapter] in
            defer {
                if self?.connecting[id]?.token == token { self?.connecting[id] = nil }
            }
            do { try await adapter.connect() }
            catch {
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
            for attempt in connecting.values { attempt.task.cancel() }
            connecting.removeAll()
        }
        for adapter in devices { adapter.setForeground(foreground) }
    }
}
