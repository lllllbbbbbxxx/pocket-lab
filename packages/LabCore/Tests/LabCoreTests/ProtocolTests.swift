import XCTest
@testable import LabCore

final class ProtocolTests: XCTestCase {
    private struct FixtureFile: Decodable { let cases: [Fixture] }
    private struct Fixture: Decodable { let name: String; let json: String; let frame_hex: String; let semantic: WireMessage }
    private var fixtureDirectory: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("specs/fixtures")
    }
    func testT08T15FixedBytesEverySplitAndConcatenation() throws {
        let file = try JSONDecoder().decode(FixtureFile.self, from: Data(contentsOf: fixtureDirectory.appendingPathComponent("v1.json")))
        var combined = Data()
        for fixture in file.cases {
            let frame = try Data(contentsOf: fixtureDirectory.appendingPathComponent(fixture.name + ".bin"))
            XCTAssertEqual(frame.map { String(format: "%02x", $0) }.joined(), fixture.frame_hex)
            XCTAssertEqual(Data(frame.dropFirst(2)), Data(fixture.json.utf8))
            for split in 0...frame.count {
                var decoder = FrameDecoder()
                let first = try decoder.feed(Data(frame.prefix(split)), now: 0)
                let second = try decoder.feed(Data(frame.dropFirst(split)), now: 0.1)
                XCTAssertEqual(first + second, [fixture.semantic], "\(fixture.name) split \(split)")
                XCTAssertEqual(decoder.bufferedByteCount, 0)
            }
            var bytewise = FrameDecoder(); var decoded: [WireMessage] = []
            for byte in frame { decoded += try bytewise.feed(Data([byte]), now: 0) }
            XCTAssertEqual(decoded, [fixture.semantic])
            var roundtrip = FrameDecoder()
            XCTAssertEqual(try roundtrip.feed(FrameCodec.encode(fixture.semantic), now: 0), [fixture.semantic])
            combined.append(frame)
        }
        var decoder = FrameDecoder()
        XCTAssertEqual(try decoder.feed(combined, now: 0), file.cases.map(\.semantic))
        XCTAssertEqual(decoder.bufferedByteCount, 0)
    }
    func testT09InvalidLengthJSONVersionUTF8AndTimeoutReset() throws {
        let invalid: [Data] = [Data([0, 0]), Data([4, 1]), Data([255, 255]), Data([0, 1, 255]), Data([0, 1, 123]), Data([0, 2, 123, 125])]
        for bytes in invalid {
            var decoder = FrameDecoder()
            XCTAssertThrowsError(try decoder.feed(bytes, now: 0))
            XCTAssertEqual(decoder.bufferedByteCount, 0)
        }
        var message = WireMessage(type: "request", id: "r", command: "ping")
        message.v = 2
        XCTAssertThrowsError(try FrameCodec.encode(message))
        var half = FrameDecoder()
        XCTAssertTrue(try half.feed(Data([0]), now: 10).isEmpty)
        XCTAssertNoThrow(try half.checkTimeout(now: 11.99))
        XCTAssertThrowsError(try half.checkTimeout(now: 12))
        XCTAssertEqual(half.bufferedByteCount, 0)
        let good = WireMessage(type: "request", id: "good", command: "ping")
        XCTAssertEqual(try half.feed(FrameCodec.encode(good), now: 13), [good])
    }
    func testT09MaximumFrameIsBounded() throws {
        var message = WireMessage(type: "request", id: "large", command: "extension", payload: ["padding": .string("")])
        let overhead = try FrameCodec.encode(message).count - 2
        message.payload["padding"] = .string(String(repeating: "a", count: 1024 - overhead))
        let frame = try FrameCodec.encode(message)
        XCTAssertEqual(frame.count, 1026)
        var decoder = FrameDecoder()
        XCTAssertTrue(try decoder.feed(Data(frame.dropLast()), now: 0).isEmpty)
        XCTAssertEqual(decoder.bufferedByteCount, 1025)
        XCTAssertEqual(try decoder.feed(Data(frame.suffix(1)), now: 1), [message])
        message.payload["padding"] = .string(String(repeating: "a", count: 1025 - overhead))
        XCTAssertThrowsError(try FrameCodec.encode(message))
    }
    func testRequestIDPrintableASCIIBoundaries() throws {
        XCTAssertNoThrow(try FrameCodec.encode(WireMessage(type: "request", id: " ", command: "ping")))
        XCTAssertNoThrow(try FrameCodec.encode(WireMessage(type: "request", id: String(repeating: "a", count: 64), command: "ping")))
        for id in ["", "\n", "中文", String(repeating: "a", count: 65)] {
            XCTAssertThrowsError(try FrameCodec.encode(WireMessage(type: "request", id: id, command: "ping")))
        }
    }
}
