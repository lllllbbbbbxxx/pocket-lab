import XCTest
@testable import LabCore

@MainActor final class LogicRestartTests: XCTestCase {
    func testImmediateShakeRestartWaitsOnlyForOwnedStream() async throws {
        let m = MockTransport(automaticallyGenerateIMU:false)
        let registry = DeviceRegistry()
        let adapter = StickS3Adapter(descriptor:m.device,transport:m)
        try registry.register(adapter)
        try await adapter.connect()
        let r = CreationRunner(registry:registry)
        let other = CreationRunner(registry:registry)
        let dice = CreationTemplates.dice(targetID:m.device.id)
        try await r.start(dice)
        r.stop()
        try await r.start(CreationTemplates.exercise(targetID:m.device.id))
        do {
            try await other.start(dice)
            XCTFail("second runner took over motion")
        } catch DeviceArchitectureError.busy {}
        XCTAssertEqual(m.receivedRequests.map(\.command),["device.info","imu.start","imu.stop","imu.start"])
        XCTAssertEqual(r.state,.running)
        r.stop()
    }
}
