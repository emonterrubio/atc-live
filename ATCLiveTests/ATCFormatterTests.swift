import XCTest
@testable import ATCLive

final class ATCFormatterTests: XCTestCase {
    func testRunwayDigits() {
        XCTAssertEqual(ATCFormatter.normalize("Runway one niner right, cleared for takeoff"),
                       "Runway 19 right, cleared for takeoff")
    }

    func testAltimeterAndSquawk() {
        XCTAssertEqual(ATCFormatter.normalize("altimeter two niner niner two"), "altimeter 2992")
        XCTAssertEqual(ATCFormatter.normalize("squawk zero four two three"), "squawk 0423")
    }

    func testCommaSeparatedDigits() {
        XCTAssertEqual(ATCFormatter.normalize("squawk four, two, one, five."), "squawk 4215.")
    }

    func testAltitudes() {
        XCTAssertEqual(ATCFormatter.normalize("maintain four thousand five hundred"), "maintain 4,500")
        XCTAssertEqual(ATCFormatter.normalize("climb to two thousand"), "climb to 2,000")
        XCTAssertEqual(ATCFormatter.normalize("one thousand two hundred feet"), "1,200 feet")
        XCTAssertEqual(ATCFormatter.normalize("five hundred feet"), "500 feet")
        XCTAssertEqual(ATCFormatter.normalize("one one thousand five hundred"), "11,500")
    }

    func testFrequency() {
        XCTAssertEqual(ATCFormatter.normalize("contact tower one one niner point seven"), "contact tower 119.7")
        XCTAssertEqual(ATCFormatter.normalize("Travis approach on one two one decimal eight"), "Travis approach on 121.8")
    }

    func testTrailingPointIsNotDecimal() {
        XCTAssertEqual(ATCFormatter.normalize("runway three two left point of view"), "runway 32 left point of view")
    }

    func testDigitsAlreadyWritten() {
        XCTAssertEqual(ATCFormatter.normalize("Runway 32L, wind 300 at 8"), "Runway 32L, wind 300 at 8")
    }

    func testNumberRanges() {
        let text = "Runway 19 right, maintain 4,500, contact 121.8"
        let found = ATCFormatter.numberRanges(in: text).map { String(text[$0]) }
        XCTAssertEqual(found, ["19", "4,500", "121.8"])
    }

    func testCallsignForms() {
        XCTAssertEqual(ATCFormatter.callsignForms("N473VL"), ["473vl", "3vl"])
        XCTAssertEqual(ATCFormatter.callsignForms("473VL"), ["473vl", "3vl"])
    }

    func testCallsignMatching() {
        XCTAssertTrue(ATCFormatter.mentions(callsign: "N473VL", in: "Sling four seven three Victor Lima, runway one niner right"))
        XCTAssertTrue(ATCFormatter.mentions(callsign: "N473VL", in: "Sling 3VL, cleared to land"))
        XCTAssertTrue(ATCFormatter.mentions(callsign: "N473VL", in: "three victor lima, say again"))
        XCTAssertFalse(ATCFormatter.mentions(callsign: "N473VL", in: "Cessna two one five, hold short"))
    }

    func testUncertainNumbers() {
        XCTAssertTrue(ATCFormatter.isUncertain(number: "2992", uncertainPieces: ["99"]))
        XCTAssertTrue(ATCFormatter.isUncertain(number: "19", uncertainPieces: ["niner"]))
        XCTAssertFalse(ATCFormatter.isUncertain(number: "32", uncertainPieces: ["99"]))
    }
}

final class TransmissionDetectorTests: XCTestCase {
    private func tone(seconds: Double, amplitude: Float) -> [Float] {
        let n = Int(seconds * 16_000)
        return (0 ..< n).map { amplitude * sin(Float($0) * 2 * .pi * 800 / 16_000) }
    }

    private func noise(seconds: Double, amplitude: Float) -> [Float] {
        let n = Int(seconds * 16_000)
        var seed: UInt32 = 12345
        return (0 ..< n).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return amplitude * (Float(seed >> 8) / Float(1 << 24) * 2 - 1)
        }
    }

    func testFindsTwoTransmissions() {
        let d = TransmissionDetector(sensitivityDB: 10)
        var clips: [DetectedClip] = []
        d.onClip = { clips.append($0) }
        d.process(noise(seconds: 2, amplitude: 0.002))
        d.process(tone(seconds: 3, amplitude: 0.3))
        d.process(noise(seconds: 2, amplitude: 0.002))
        d.process(tone(seconds: 1.5, amplitude: 0.3))
        d.process(noise(seconds: 2, amplitude: 0.002))
        XCTAssertEqual(clips.count, 2)
        XCTAssertEqual(clips[0].startSeconds, 2 - 0.3 + 0.04, accuracy: 0.1)
        XCTAssertEqual(clips[0].duration, 3 + 0.3 + 0.2, accuracy: 0.15)
    }

    func testIgnoresBlips() {
        let d = TransmissionDetector(sensitivityDB: 10)
        var clips = 0
        var discards = 0
        d.onClip = { _ in clips += 1 }
        d.onDiscard = { discards += 1 }
        d.process(noise(seconds: 2, amplitude: 0.002))
        d.process(tone(seconds: 0.1, amplitude: 0.3))
        d.process(noise(seconds: 2, amplitude: 0.002))
        XCTAssertEqual(clips, 0)
        XCTAssertEqual(discards, 1)
    }

    func testCutsLongTransmissions() {
        let d = TransmissionDetector(sensitivityDB: 10)
        var clips: [DetectedClip] = []
        d.onClip = { clips.append($0) }
        d.process(noise(seconds: 2, amplitude: 0.002))
        d.process(tone(seconds: 60, amplitude: 0.3))   // ATIS
        d.process(noise(seconds: 2, amplitude: 0.002))
        XCTAssertGreaterThanOrEqual(clips.count, 2)
        XCTAssertTrue(clips.allSatisfy { $0.duration <= 28.5 })
    }

    func testFlushEndsOpenTransmission() {
        let d = TransmissionDetector(sensitivityDB: 10)
        var clips = 0
        d.onClip = { _ in clips += 1 }
        d.process(noise(seconds: 2, amplitude: 0.002))
        d.process(tone(seconds: 2, amplitude: 0.3))
        d.flush()
        XCTAssertEqual(clips, 1)
    }
}
