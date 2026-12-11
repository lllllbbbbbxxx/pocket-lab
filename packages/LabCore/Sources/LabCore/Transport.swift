import Foundation

public enum BLEIdentifiers {
    public static let service = "B58A1000-6D9F-4D42-8F25-2A89B76C1000"
    public static let write = "B58A1001-6D9F-4D42-8F25-2A89B76C1000"
    public static let notify = "B58A1002-6D9F-4D42-8F25-2A89B76C1000"
}
public enum TransportEvent {
    case discovered(DeviceDescriptor)
    case discovering(generation: UInt64)
    /// GATT 服务、写入特征和通知订阅均已确认；Session 仍需 device.info 握手。
    case connected(generation: UInt64)
    case data(Data, generation: UInt64)
    case disconnected(String, generation: UInt64)
    case failed(String, generation: UInt64)
    case unavailable(TransportAvailability)
}
/// Transport 只移动字节。所有回调在 MainActor 上，generation 隔离旧连接。
@MainActor public protocol LabTransport: AnyObject {
    var onEvent: ((TransportEvent) -> Void)? { get set }
    func startScan()
    func stopScan()
    func connect(to device: DeviceDescriptor, generation: UInt64)
    func disconnect()
    func send(_ data: Data, generation: UInt64) async throws
}
