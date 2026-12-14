import XCTest
@testable import LabCore

@MainActor final class BatteryTests: XCTestCase {
    private func rig(_ level: JSONValue?) async throws -> (MockTransport, StickS3Adapter, DeviceRegistry) {
        let radio = MockTransport()
        if let level {
            radio.capabilities.append("device.battery")
            radio.batteryReading = level
        }
        let adapter = StickS3Adapter(descriptor: radio.device, transport: radio)
        let registry = DeviceRegistry()
        try registry.register(adapter)
        try await adapter.connect()
        return (radio, adapter, registry)
    }
    private func until(_ match: () -> Bool) async throws {
        for _ in 0..<200 {
            if match() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw LabError.timeout("battery")
    }

    func testAutoReadAndReconnect() async throws {
        let (m,a,_) = try await rig(.number(0))
        try await until { a.batteryPercent == 0 }
        XCTAssertTrue(a.capabilities.supports(.battery))
        XCTAssertEqual(m.receivedRequests.map(\.command),["device.info","device.battery"])
        a.disconnect()
        XCTAssertNil(a.batteryPercent)
        m.batteryReading = .number(100)
        try await a.connect()
        try await until { a.batteryPercent == 100 }
        XCTAssertEqual(m.receivedRequests.map(\.command),["device.info","device.battery","device.info","device.battery"])
        a.setForeground(false)
        XCTAssertNil(a.batteryPercent)
    }

    func testNoCapabilityNoProbing() async throws {
        let (m,a,r) = try await rig(nil)
        XCTAssertFalse(a.capabilities.supports(.battery))
        XCTAssertNil(a.batteryPercent)
        do {
            _ = try await BlockExecutor(registry:r).execute(.batteryLevel, targetID:m.device.id)
            XCTFail("unsupported")
        } catch DeviceArchitectureError.unsupportedCapability(.battery) {}
        XCTAssertEqual(m.receivedRequests.map(\.command),["device.info"])
        a.disconnect()
    }

    func testInvalidClearsReadingAndDoesNotDropLink() async throws {
        let (m,a,r) = try await rig(.number(75))
        try await until { a.batteryPercent == 75 }
        for value in [JSONValue.number(-1),.number(101),.number(1.5),.bool(true),.string("50"),.null] {
            m.batteryReading = value
            do {
                _ = try await BlockExecutor(registry:r).execute(.batteryLevel,targetID:m.device.id)
                XCTFail("accepted invalid response")
            } catch {}
            XCTAssertNil(a.batteryPercent)
            XCTAssertEqual(a.state,.ready)
        }
        a.disconnect()
    }

    func testResultIsReusableAfterReload() async throws {
        let (m,a,r) = try await rig(.number(82))
        try await until { a.batteryPercent == 82 }
        m.batteryReading = .number(17)
        let id = UUID()
        let work = CreationDefinition(id:"test",name:"test",targetID:m.device.id,when:.manual,actions:[
            .init(blockID:.batteryLevel,stepID:id),
            .init(blockID:.compare,input:.branch(.step(id),.less,20,
                then:.init(blockID:.displayText,input:.text(.value(.step(id),prefix:"LOW ",suffix:"%"),color:.white)),
                otherwise:.init(blockID:.clearDisplay)))
        ])
        let saved = try JSONDecoder().decode(SavedCreation.self, from:JSONEncoder().encode(SavedCreation(work)))
        let runner = CreationRunner(registry:r)
        try await runner.start(saved.definition(targetID:m.device.id))
        try runner.manualTrigger()
        try await until { runner.completedExecutionCount == 1 }
        XCTAssertEqual(m.displayedText,"LOW 17%")
        XCTAssertEqual(a.batteryPercent,17)
        print("BATTERY",runner.trace)
        runner.stop()
        a.disconnect()
    }
}
