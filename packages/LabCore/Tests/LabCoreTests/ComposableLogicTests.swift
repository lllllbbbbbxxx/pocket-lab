import XCTest
@testable import LabCore

@MainActor final class ComposableLogicTests: XCTestCase {
    private func rig() async throws -> (MockTransport, CreationRunner) {
        let radio = MockTransport(automaticallyGenerateIMU: false)
        let registry = DeviceRegistry()
        let adapter = StickS3Adapter(descriptor: radio.device, transport: radio)
        try registry.register(adapter)
        try await adapter.connect()
        return (radio, CreationRunner(registry: registry))
    }
    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<600 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for execution")
    }
    private func shake(_ m: MockTransport) {
        m.emitIMU(ax: 0, ay: 0, az: 1)
        m.emitIMU(ax: 1, ay: 0, az: 1)
    }
    private func show(_ source: NumberSource) -> CreationAction {
        .init(blockID: .displayText, input: .text(.value(source, prefix: "", suffix: ""), color: .white))
    }
    private func reject(_ r: CreationRunner, _ d: CreationDefinition) async {
        do { try await r.start(d); XCTFail("Accepted invalid creation") } catch {}
    }

    func testDicePersistenceAndReference() async throws {
        let (m,r) = try await rig()
        let d = CreationTemplates.dice(targetID: m.device.id)
        XCTAssertEqual(d.actions.map(\.blockID), [.randomNumber,.displayText])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try CreationLibrary(fileURL: url).save(d)
        let copy = try XCTUnwrap(CreationLibrary(fileURL: url).works.first).definition(targetID: m.device.id)
        try await r.start(copy)
        shake(m)
        try await eventually { r.completedExecutionCount == 1 }
        let roll = try XCTUnwrap(Int(m.displayedText))
        XCTAssertTrue((1...6).contains(roll))
        XCTAssertEqual(r.trace.count, 2)
        XCTAssertTrue(r.trace[0].contains(String(roll)))
        print("TRACE dice",r.trace)
        r.stop()
        let id = UUID()
        let random = CreationAction(blockID: .randomNumber, input: .random(7,7), stepID: id)
        try await r.start(.init(id:"custom",name:"custom",targetID:m.device.id,when:.manual,
                                actions:[random,.init(blockID:.incrementCounter),show(.step(id))]))
        try r.manualTrigger()
        try await eventually { r.completedExecutionCount == 1 }
        XCTAssertEqual(m.displayedText,"7")
        r.stop()
    }

    func testInvalidAndLimits() async throws {
        let (m,r) = try await rig()
        let id = UUID()
        let a = CreationAction(blockID:.randomNumber,input:.random(1,6),stepID:id)
        func work(_ items: [CreationAction]) -> CreationDefinition {
            .init(id:"test",name:"test",targetID:m.device.id,when:.manual,actions:items)
        }
        for items in [[a,a], [show(.step(id)),a], [show(.step(UUID()))],
                      [.init(blockID:.wait,input:.wait(seconds:1),stepID:id),show(.step(id))],
                      [.init(blockID:.randomNumber,input:.random(5,1))],
                      [.init(blockID:.randomNumber,input:.random(0,15),stepID:id),.init(blockID:.wait,input:.delay(.step(id)))],
                      [.init(blockID:.compare,input:.branch(.counter,.equal,0,then:a,otherwise:.init(blockID:.wait,input:.wait(seconds:12))))]] as [[CreationAction]] {
            await reject(r,work(items))
        }
        await reject(r,.init(id:"bad",name:"bad",targetID:m.device.id,when:.timer(seconds:0,repeats:true),actions:[a]))
        XCTAssertEqual(m.receivedRequests.map(\.command),["device.info"])
        let many = (0..<17).map { _ in CreationAction(blockID:.incrementCounter,stepID:UUID()) }
        await reject(r,work(many))
        try await r.start(work(Array(many.prefix(16))))
        try r.manualTrigger()
        try await eventually { r.completedExecutionCount == 1 }
        XCTAssertEqual(r.context.counter,16)
        r.stop()
    }

    func testExerciseAndBranches() async throws {
        let (m,r) = try await rig()
        let d = CreationTemplates.exercise(targetID:m.device.id)
        let copy = try JSONDecoder().decode(SavedCreation.self,from:JSONEncoder().encode(SavedCreation(d)))
        try await r.start(.init(id:"renamed",name:"new",targetID:m.device.id,when:copy.when,actions:copy.actions,shakeCooldown:0))
        for n in 1...5 {
            shake(m)
            try await eventually { r.completedExecutionCount == n }
            XCTAssertEqual(m.displayedText, n == 5 ? "DONE" : "\(n)/5")
            if n == 1 || n == 5 { print("TRACE exercise",r.trace) }
        }
        XCTAssertEqual(m.receivedRequests.filter { $0.command == "display.text" }.count,5)
        r.stop()
    }

    func testReactionButtonWindowAndStop() async throws {
        let (m,r) = try await rig()
        let d = CreationTemplates.reaction(targetID:m.device.id)
        try await r.start(d)
        try r.manualTrigger()
        try await eventually { m.displayedText == "READY" }
        m.emitButton("A")
        try await eventually { r.waitingButton == "A" }
        XCTAssertEqual(m.displayedText,"GO")
        m.emitButton("B")
        try await Task.sleep(for:.milliseconds(60))
        XCTAssertEqual(r.completedExecutionCount,0)
        m.emitButton("A")
        try await eventually { r.completedExecutionCount == 1 }
        XCTAssertTrue(m.displayedText.hasSuffix("ms"))
        print("TRACE reaction",r.trace)
        r.stop()
        let gate = CreationAction(blockID:.waitForButton,input:.button("A",timeout:1))
        let quick = CreationDefinition(id:"abc",name:"abc",targetID:m.device.id,when:.manual,actions:[gate,.init(blockID:.incrementCounter)])
        try await r.start(quick)
        try r.manualTrigger()
        try await eventually { r.waitingButton == "A" }
        r.stop()
        m.emitButton("A")
        try await r.start(quick)
        try r.manualTrigger()
        try await eventually { r.state == .failed }
        XCTAssertEqual(r.failedStep,1)
        XCTAssertEqual(r.context.counter,0)
        XCTAssertNil(r.waitingButton)
    }

    func testBusyShakeQueueAndDisconnect() async throws {
        let (m,r) = try await rig()
        let d = CreationDefinition(id:"queue",name:"queue",targetID:m.device.id,when:.shake(threshold:0.35),
           actions:[.init(blockID:.wait,input:.wait(seconds:0.2)),.init(blockID:.incrementCounter)],shakeCooldown:0)
        try await r.start(d)
        shake(m)
        try await eventually { r.currentStep == 1 }
        shake(m)
        try await eventually { r.pendingTriggerCount == 2 }
        try await eventually { r.completedExecutionCount == 2 }
        XCTAssertEqual(r.context.counter,2)
        shake(m)
        try await eventually { r.currentStep == 1 }
        m.simulateDisconnect()
        try await eventually { r.state == .stopped }
        try await Task.sleep(for:.milliseconds(300))
        XCTAssertEqual(r.context.counter,2)
        XCTAssertEqual(r.pendingTriggerCount,0)
        XCTAssertNil(r.currentStep)
    }

    func testTimersBoundedAndCancellation() async throws {
        let (m,r) = try await rig()
        func timer(_ repeats: Bool) -> CreationDefinition {
            .init(id:"timer",name:"timer",targetID:m.device.id,when:.timer(seconds:0.5,repeats:repeats),
                  actions:[.init(blockID:.wait,input:.wait(seconds:0.8)),.init(blockID:.incrementCounter)])
        }
        try await r.start(timer(false))
        try await eventually { r.completedExecutionCount == 1 }
        XCTAssertEqual(r.startedExecutionCount,1)
        try await r.start(timer(true))
        try await eventually { r.missedTimerTicks >= 1 }
        XCTAssertEqual(r.pendingTriggerCount,1)
        r.setForeground(false)
        try await Task.sleep(for:.milliseconds(700))
        XCTAssertEqual(r.context.counter,0)
        XCTAssertEqual(r.state,.stopped)
        XCTAssertEqual(r.startedExecutionCount,1)
    }
}
