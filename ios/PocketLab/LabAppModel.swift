import Foundation
import Observation
import LabCore

/// 这里只管理用户选择哪种连接。业务状态和通信规则均由 LabCore 持有。
@Observable @MainActor
final class LabAppModel {
    private(set) var session: DeviceSession?
    private(set) var mock: MockTransport?
    private(set) var modeName = "尚未选择"

    init() {
        if ProcessInfo.processInfo.arguments.contains("--mock") {
            chooseMock()
        }
    }

    func chooseMock() {
        session?.disconnect()
        let transport = MockTransport(automaticallyGenerateIMU: true)
        if ProcessInfo.processInfo.arguments.contains("--mock-timeout") {
            transport.droppedCommands = ["display.text"]
        }
        mock = transport
        session = DeviceSession(transport: transport)
        modeName = "模拟设备"
    }

    func chooseBluetooth() {
        session?.disconnect()
        mock = nil
        session = DeviceSession(transport: CoreBluetoothTransport())
        modeName = "真实蓝牙设备"
    }
}
