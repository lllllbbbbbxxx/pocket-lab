import XCTest
@testable import LabCore

@MainActor final class LogicBoundsTests: XCTestCase {
    private func setupRunner() async throws -> (MockTransport, CreationRunner) {
        let device = MockTransport(automaticallyGenerateIMU: false)
        let registry = DeviceRegistry()
        let adapter = StickS3Adapter(descriptor: device.device, transport: device)
        try registry.register(adapter)
        try await adapter.connect()
        return (device, CreationRunner(registry: registry))
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw LabError.timeout("测试等待")
    }

    func testDisplayBudgetAndSingleInFlight() async throws {
        let (m,r) = try await setupRunner()
        let items = (1...16).map {
            CreationAction(blockID:.displayText, input:.text(.literal(String($0)),color:.white), stepID:UUID())
        }
        let fork = CreationAction(blockID:.compare,input:.branch(.counter,.equal,0,
                                    then:items[14],otherwise:items[15]),stepID:UUID())
        func work(_ steps: [CreationAction]) -> CreationDefinition {
            .init(id:"many",name:"many",targetID:m.device.id,when:.manual,actions:steps)
        }
        do {
            try await r.start(work(Array(items.prefix(14)) + [fork]))
            XCTFail("Accepted 17 blocks including both alternatives")
        } catch {}
        try await r.start(work(items))
        m.holdResponses = true
        try r.manualTrigger()
        for i in 1...16 {
            try await waitUntil { m.receivedRequests.count >= i+1 }
            try await Task.sleep(for:.milliseconds(10))
            XCTAssertEqual(m.receivedRequests.count,i+1)
            XCTAssertEqual(r.lastCompletedActionCount,i-1)
            XCTAssertEqual(r.currentStep,i)
            m.releaseResponses()
        }
        try await waitUntil { r.completedExecutionCount == 1 }
        XCTAssertEqual(r.lastConfirmedText,"16")
        XCTAssertEqual(r.trace.count,16)
        print("TRACE serial displays",r.lastCompletedActionCount,"confirmed, max in flight 1")
        r.stop()
    }

    func testRepeatingStopsAndButtonDisconnectDoesNotResume() async throws {
        let (m,r) = try await setupRunner()
        try await r.start(.init(id:"ticks",name:"ticks",targetID:m.device.id,
                              when:.timer(seconds:0.5,repeats:true),actions:[.init(blockID:.incrementCounter)]))
        try await waitUntil { r.completedExecutionCount >= 2 }
        r.stop()
        let ticks = r.context.counter
        try await Task.sleep(for:.milliseconds(600))
        XCTAssertEqual(r.context.counter,ticks)
        print("TRACE timer",ticks,"ticks, unchanged after stop")
        try await r.start(.init(id:"wait",name:"wait",targetID:m.device.id,when:.manual,
                            actions:[.init(blockID:.waitForButton,input:.button("A",timeout:10)),.init(blockID:.incrementCounter)]))
        try r.manualTrigger()
        try await waitUntil { r.waitingButton == "A" }
        m.simulateDisconnect()
        try await waitUntil { r.state == .stopped }
        XCTAssertNil(r.waitingButton)
        XCTAssertEqual(r.context.counter,0)
        XCTAssertEqual(r.completedExecutionCount,0)
    }
}
