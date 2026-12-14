import Foundation
@preconcurrency import CoreBluetooth
import LabCore

@MainActor protocol BluetoothTransport: LabTransport {
    var onSystemDevices: (([DeviceDescriptor]) -> Void)? { get set }
}

/// Only this adapter knows Core Bluetooth. UI and Session see framed bytes instead.
/// All delegate callbacks arrive on the main queue, matching LabTransport's MainActor.
@MainActor
final class CoreBluetoothTransport: NSObject, BluetoothTransport {
    var onEvent: ((TransportEvent) -> Void)?
    var onSystemDevices: (([DeviceDescriptor]) -> Void)?
    private var systemRefresh: Task<Void, Never>?
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var peripheralDelegate: PeripheralCallbacks?
    private var rx: CBCharacteristic?
    private var tx: CBCharacteristic?
    private var selected: DeviceDescriptor?
    private var generation: UInt64 = 0
    private var wantsScan = false
    private var wantsConnection = false
    private var subscribed = false
    private var connectionStarted = false
    private var writer: PendingWrite?
    private var writeDeadline: Task<Void, Never>?
    private let serviceID = CBUUID(string: BLEIdentifiers.service)
    private let writeID = CBUUID(string: BLEIdentifiers.write)
    private let notifyID = CBUUID(string: BLEIdentifiers.notify)

    private struct PendingWrite {
        let token: UUID
        let bytes: Data
        var offset: Int
        let generation: UInt64
        let completion: CheckedContinuation<Void, Error>
    }

    func startScan() {
        disconnect()
        wantsScan = true
        replaceCentral()
    }

    func stopScan() {
        wantsScan = false
        systemRefresh?.cancel()
        systemRefresh = nil
        if let central, central.state == .poweredOn, central.isScanning { central.stopScan() }
    }

    func connect(to device: DeviceDescriptor, generation: UInt64) {
        disconnect()
        guard !device.isMock else {
            onEvent?(.failed("真实蓝牙入口不能连接模拟设备", generation: generation))
            return
        }
        self.generation = generation
        selected = device
        wantsConnection = true
        // A new manager and delegate epoch prevent a previous connect/cancel callback
        // from being interpreted as this attempt, even for the same peripheral UUID.
        replaceCentral()
    }

    func disconnect() {
        stopScan()
        wantsConnection = false
        connectionStarted = false
        subscribed = false
        finishWrite(.failure(LabError.disconnected("连接已关闭")))
        peripheral?.delegate = nil
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        central?.delegate = nil
        central = nil
        peripheral = nil
        peripheralDelegate = nil
        rx = nil
        tx = nil
        selected = nil
    }

    private func replaceCentral() {
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    private func actWhenPoweredOn() {
        guard let central, central.state == .poweredOn else { return }
        if wantsScan {
            central.scanForPeripherals(withServices: [serviceID],
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            // A single-central peripheral may no longer advertise while iOS holds the link.
            // Only look up our service, and only during this foreground scan.
            systemRefresh?.cancel()
            systemRefresh = Task { @MainActor [weak self, weak central] in
                for _ in 0..<5 {
                    guard !Task.isCancelled, let self, let central, central === self.central,
                          self.wantsScan, central.state == .poweredOn else { return }
                    let peers = central.retrieveConnectedPeripherals(withServices: [self.serviceID])
                    self.onSystemDevices?(peers.map {
                        DeviceDescriptor(id: $0.identifier, name: $0.name ?? "Pocket Lab 兼容设备")
                    })
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            }
        } else if wantsConnection, !connectionStarted, let selected {
            let linked = central.retrieveConnectedPeripherals(withServices: [serviceID])
                .first { $0.identifier == selected.id }
            guard let device = linked ?? central.retrievePeripherals(withIdentifiers: [selected.id]).first else {
                fail("找不到已选设备，请重新扫描")
                return
            }
            connectionStarted = true
            peripheral = device
            let callbacks = PeripheralCallbacks(owner: self, generation: generation)
            peripheralDelegate = callbacks
            device.delegate = callbacks
            central.connect(device, options: nil)
        }
    }

    func send(_ data: Data, generation: UInt64) async throws {
        guard generation == self.generation, subscribed, rx != nil,
              peripheral?.state == .connected else { throw LabError.notReady }
        guard !data.isEmpty, data.count <= 1026 else {
            throw LabError.protocolViolation("写入帧必须为 1…1026 字节")
        }
        guard writer == nil else { throw LabError.queueFull }
        try Task.checkCancellation()
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                writer = PendingWrite(token: token, bytes: data, offset: 0, generation: generation,
                                      completion: continuation)
                writeDeadline = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    guard let self, self.writer?.token == token else { return }
                    self.fail("蓝牙写入确认超时；半帧连接已关闭")
                }
                writeNextChunk()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.writer?.token == token else { return }
                // Once any fragment might have left, cancellation must terminate
                // the stream rather than letting the next request finish its frame.
                self.fail("蓝牙写入已取消；半帧连接已关闭")
            }
        }
    }

    private func writeNextChunk() {
        guard var pending = writer, let peripheral, let rx else { return }
        let limit = peripheral.maximumWriteValueLength(for: .withResponse)
        guard limit > 0 else { fail("系统报告无可用蓝牙写入长度"); return }
        let end = min(pending.offset + limit, pending.bytes.count)
        let chunk = pending.bytes.subdata(in: pending.offset..<end)
        pending.offset = end
        writer = pending
        peripheral.writeValue(chunk, for: rx, type: .withResponse)
    }

    private func finishWrite(_ result: Result<Void, Error>) {
        writeDeadline?.cancel()
        writeDeadline = nil
        let completion = writer?.completion
        writer = nil
        completion?.resume(with: result)
    }

    private func fail(_ message: String) {
        let epoch = generation
        disconnect()
        onEvent?(.failed(message, generation: epoch))
    }

    fileprivate func isCurrent(_ device: CBPeripheral, _ epoch: UInt64) -> Bool {
        wantsConnection && epoch == generation && peripheral === device
    }

    fileprivate func discoveredServices(_ device: CBPeripheral, epoch: UInt64, error: Error?) {
        guard isCurrent(device, epoch) else { return }
        if let error { fail("服务发现失败：\(error.localizedDescription)"); return }
        guard let service = device.services?.first(where: { $0.uuid == serviceID }) else {
            fail("设备不提供 Pocket Lab 服务"); return
        }
        device.discoverCharacteristics([writeID, notifyID], for: service)
    }

    fileprivate func discoveredCharacteristics(_ device: CBPeripheral, service: CBService,
                                              epoch: UInt64, error: Error?) {
        guard isCurrent(device, epoch), service.uuid == serviceID else { return }
        if let error { fail("特征发现失败：\(error.localizedDescription)"); return }
        guard let write = service.characteristics?.first(where: { $0.uuid == writeID }),
              let notify = service.characteristics?.first(where: { $0.uuid == notifyID }),
              write.properties.contains(.write), notify.properties.contains(.notify) else {
            fail("设备缺少可确认写入或通知特征"); return
        }
        rx = write
        tx = notify
        device.setNotifyValue(true, for: notify)
    }

    fileprivate func notificationChanged(_ device: CBPeripheral, characteristic: CBCharacteristic,
                                        epoch: UInt64, error: Error?) {
        guard isCurrent(device, epoch), characteristic === tx else { return }
        if let error { fail("订阅失败：\(error.localizedDescription)"); return }
        guard characteristic.isNotifying else { fail("设备通知订阅已停止"); return }
        guard !subscribed else { return }
        subscribed = true
        // This only means transport ready. Session performs device.info before Ready.
        onEvent?(.connected(generation: epoch))
    }

    fileprivate func received(_ device: CBPeripheral, characteristic: CBCharacteristic,
                              epoch: UInt64, error: Error?) {
        guard isCurrent(device, epoch), characteristic === tx, subscribed else { return }
        if let error { fail("接收通知失败：\(error.localizedDescription)"); return }
        guard let data = characteristic.value, !data.isEmpty else { return }
        onEvent?(.data(data, generation: epoch))
    }

    fileprivate func didWrite(_ device: CBPeripheral, characteristic: CBCharacteristic,
                              epoch: UInt64, error: Error?) {
        guard isCurrent(device, epoch), characteristic === rx,
              let pending = writer, pending.generation == epoch else { return }
        if let error { fail("写入失败：\(error.localizedDescription)"); return }
        if pending.offset == pending.bytes.count { finishWrite(.success(())) }
        else { writeNextChunk() }
        // A BLE ACK is not a device execution ACK. Session keeps waiting for response.id.
    }

    fileprivate func servicesInvalidated(_ device: CBPeripheral, epoch: UInt64) {
        guard isCurrent(device, epoch) else { return }
        fail("设备服务已变化，请重新连接")
    }
}

extension CoreBluetoothTransport: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        switch central.state {
        case .poweredOn: actWhenPoweredOn()
        case .poweredOff:
            disconnect()
            onEvent?(.unavailable(.poweredOff))
        case .unauthorized:
            disconnect()
            onEvent?(.unavailable(.unauthorized))
        case .unsupported:
            disconnect()
            onEvent?(.unavailable(.unsupported))
        case .resetting:
            if wantsConnection { fail("蓝牙系统正在重置") }
            else if wantsScan { onSystemDevices?([]) }
        case .unknown: break // Session's finite scan/connect deadline still applies.
        @unknown default: fail("未知蓝牙系统状态")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, wantsScan else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? peripheral.name ?? "Pocket Lab 兼容设备"
        onEvent?(.discovered(DeviceDescriptor(id: peripheral.identifier, name: name)))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, isCurrent(peripheral, generation) else { return }
        onEvent?(.discovering(generation: generation))
        peripheral.discoverServices([serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        guard central === self.central, isCurrent(peripheral, generation) else { return }
        fail("无法连接：\(error?.localizedDescription ?? "设备无响应")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard central === self.central, isCurrent(peripheral, generation) else { return }
        let epoch = generation
        let message = error?.localizedDescription ?? "设备已断开"
        disconnect()
        onEvent?(.disconnected(message, generation: epoch))
    }
}

/// Each connection owns a distinct delegate with an immutable generation.
@MainActor
private final class PeripheralCallbacks: NSObject, @preconcurrency CBPeripheralDelegate {
    weak var owner: CoreBluetoothTransport?
    let generation: UInt64
    init(owner: CoreBluetoothTransport, generation: UInt64) {
        self.owner = owner; self.generation = generation
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        owner?.discoveredServices(peripheral, epoch: generation, error: error)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        owner?.discoveredCharacteristics(peripheral, service: service, epoch: generation, error: error)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        owner?.notificationChanged(peripheral, characteristic: characteristic, epoch: generation, error: error)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        owner?.received(peripheral, characteristic: characteristic, epoch: generation, error: error)
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        owner?.didWrite(peripheral, characteristic: characteristic, epoch: generation, error: error)
    }
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        owner?.servicesInvalidated(peripheral, epoch: generation)
    }
}
