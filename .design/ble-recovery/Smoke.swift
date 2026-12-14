import Foundation
import LabCore

// Feed discovery snapshots separately from the framed handshake, without using a radio.
@MainActor final class Radio: BluetoothTransport {
    var onEvent: ((TransportEvent) -> Void)?
    var onSystemDevices: (([DeviceDescriptor]) -> Void)?
    let wire = MockTransport(automaticallyGenerateIMU: false)
    var requested: UUID?
    func startScan() {}
    func stopScan() {}
    func connect(to device: DeviceDescriptor, generation: UInt64) {
        requested = device.id
        wire.onEvent = onEvent
        wire.connect(to: wire.device, generation: generation)
    }
    func disconnect() { wire.disconnect() }
    func send(_ data: Data, generation: UInt64) async throws {
        try await wire.send(data, generation: generation)
    }
}

@main struct RecoverySmoke {
    @MainActor static func main() async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        var radios: [Radio] = []
        func newModel() -> LabAppModel {
            LabAppModel(recentDeviceURL: cache, makeBluetooth: {
                let radio = Radio()
                radios.append(radio)
                return radio
            })
        }
        let a = DeviceDescriptor(id: UUID(), name: "Pocket Lab StickS3")
        let b = DeviceDescriptor(id: UUID(), name: a.name)
        let model = newModel()
        model.chooseBluetooth()
        model.scan()
        let first = radios.last!
        let late = first.onSystemDevices!
        late([a, a, first.wire.device])
        precondition(model.discoveredDevices == [a] && model.systemDeviceIDs.contains(a.id))
        precondition(model.selectedDevice == nil && first.requested == nil && model.recentDevice == nil)
        first.onEvent?(.discovered(a))
        first.onEvent?(.discovered(b))
        first.onEvent?(.discovered(first.wire.device))
        precondition(Set(model.discoveredDevices.map(\.id)) == [a.id, b.id] && model.discoveredDevices.count == 2)
        late([])
        precondition(model.systemDeviceIDs.isEmpty && model.discoveredDevices.count == 2)
        model.scan()
        late([a])
        precondition(model.discoveredDevices.isEmpty)
        let current = radios.last!
        current.onSystemDevices?([b])
        model.connectDiscovered(b)
        for _ in 0..<150 where model.recentDevice == nil { try await Task.sleep(for: .milliseconds(20)) }
        let link = radios.last!
        precondition(link.requested == b.id && model.selectedDevice?.state == .ready)
        precondition(link.wire.receivedRequests.map(\.command) == ["device.info"])
        precondition(model.recentDevice?.id == b.id)
        model.disconnectTarget(b.id)
        let cold = newModel()
        precondition(cold.recentDevice?.id == b.id && cold.devices.isEmpty && cold.discoveredDevices.isEmpty)
        cold.chooseBluetooth()
        cold.scan()
        let old = radios.last!.onSystemDevices!
        radios.last!.onEvent?(.unavailable(.poweredOff))
        old([a])
        precondition(cold.discoveryError == TransportAvailability.poweredOff.message && cold.discoveredDevices.isEmpty)
        cold.scan()
        let background = radios.last!.onSystemDevices!
        cold.setForeground(false)
        background([a])
        precondition(cold.discoveredDevices.isEmpty && cold.discoveryState == .idle)
        cold.setForeground(true)
        cold.chooseBluetooth()
        cold.scan()
        let stale = radios.last!.onSystemDevices!
        cold.chooseMock()
        cold.scan()
        stale([a])
        precondition(cold.discoveredDevices.count == 1 && cold.discoveredDevices[0].isMock)
        cold.connectDiscovered(cold.discoveredDevices[0])
        for _ in 0..<150 where cold.selectedDevice?.state != .ready { try await Task.sleep(for: .milliseconds(20)) }
        precondition(cold.selectedDevice?.state == .ready && newModel().recentDevice?.id == b.id)
        let empty = newModel()
        empty.chooseBluetooth()
        empty.scan()
        try await Task.sleep(for: .seconds(10.5))
        precondition(empty.discoveryState == .idle && empty.scanHint != nil && empty.discoveredDevices.isEmpty)
        empty.scan()
        precondition(empty.scanHint == nil)
        radios.last!.onSystemDevices?([a])
        empty.connectDiscovered(a)
        radios.last!.wire.automaticallyConnect = false
        try await Task.sleep(for: .milliseconds(100))
        empty.disconnectTarget(a.id)
        precondition(newModel().recentDevice?.id == b.id)
        print("BLE RECOVERY SMOKE PASS (simulated)")
    }
}
