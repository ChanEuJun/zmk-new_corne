import XCTest
@testable import BatteryCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

final class LabelHalvesTests: XCTestCase {
    func testNoDescriptorIsLeft() {
        let r = labelHalves(characteristics: [(nil, 91)], timestamp: t0)
        XCTAssertEqual(r.left, 91)
        XCTAssertNil(r.right)
        XCTAssertFalse(r.rightReported)
        XCTAssertEqual(r.timestamp, t0)
    }

    func testEmptyDescriptorIsLeft() {
        XCTAssertEqual(labelHalves(characteristics: [("", 50)]).left, 50)
        XCTAssertEqual(labelHalves(characteristics: [("  \0", 50)]).left, 50)
    }

    func testPeripheral0IsRight() {
        let r = labelHalves(characteristics: [(nil, 91), ("Peripheral 0", 85)])
        XCTAssertEqual(r.left, 91)
        XCTAssertEqual(r.right, 85)
        XCTAssertTrue(r.rightReported)
    }

    func testOrderDoesNotMatter() {
        let r = labelHalves(characteristics: [("Peripheral 0", 85), (nil, 91)])
        XCTAssertEqual(r.left, 91)
        XCTAssertEqual(r.right, 85)
    }

    func testRightZeroIsNoReadingButReported() {
        let r = labelHalves(characteristics: [(nil, 91), ("Peripheral 0", 0)])
        XCTAssertNil(r.right)
        XCTAssertTrue(r.rightReported)
    }

    func testLeftZeroIsRealValue() {
        XCTAssertEqual(labelHalves(characteristics: [(nil, 0)]).left, 0)
    }

    func testUnknownLabelsIgnored() {
        let r = labelHalves(characteristics: [(nil, 91), ("Peripheral 1", 40), ("Foo", 12)])
        XCTAssertEqual(r.left, 91)
        XCTAssertNil(r.right)
        XCTAssertFalse(r.rightReported)
    }

    func testValuesOver100Rejected() {
        let r = labelHalves(characteristics: [(nil, 101), ("Peripheral 0", 255)])
        XCTAssertNil(r.left)
        XCTAssertNil(r.right)
    }

    func test100Accepted() {
        XCTAssertEqual(labelHalves(characteristics: [(nil, 100)]).left, 100)
    }

    func testEmpty() {
        let r = labelHalves(characteristics: [])
        XCTAssertNil(r.left)
        XCTAssertNil(r.right)
        XCTAssertFalse(r.rightReported)
    }

    func testDescriptorTrimmed() {
        let r = labelHalves(characteristics: [("Peripheral 0\0", 70)])
        XCTAssertEqual(r.right, 70)
    }
}

final class LowBatteryMonitorTests: XCTestCase {
    private func reading(_ l: Int?, _ r: Int?) -> BatteryReading {
        BatteryReading(left: l, right: r, rightReported: true, timestamp: t0)
    }

    func testFirstReadingBelowThresholdFires() {
        var m = LowBatteryMonitor()
        XCTAssertEqual(m.process(reading(15, 80)), [.left])
    }

    func testFirstReadingAboveDoesNotFire() {
        var m = LowBatteryMonitor()
        XCTAssertEqual(m.process(reading(20, 80)), [])
    }

    func testCrossingFiresOnce() {
        var m = LowBatteryMonitor()
        XCTAssertEqual(m.process(reading(50, 50)), [])
        XCTAssertEqual(m.process(reading(50, 19)), [.right])
        XCTAssertEqual(m.process(reading(50, 18)), [])
        XCTAssertEqual(m.process(reading(50, 10)), [])
    }

    func testHysteresisFlickerDoesNotSpam() {
        var m = LowBatteryMonitor()
        XCTAssertEqual(m.process(reading(19, 80)), [.left])
        XCTAssertEqual(m.process(reading(20, 80)), [])
        XCTAssertEqual(m.process(reading(19, 80)), [])
        XCTAssertEqual(m.process(reading(24, 80)), [])
        XCTAssertEqual(m.process(reading(19, 80)), [])
    }

    func testRearmsAt25() {
        var m = LowBatteryMonitor()
        XCTAssertEqual(m.process(reading(19, 80)), [.left])
        XCTAssertEqual(m.process(reading(25, 80)), [])
        XCTAssertEqual(m.process(reading(19, 80)), [.left])
    }

    func testHalvesIndependent() {
        var m = LowBatteryMonitor()
        XCTAssertEqual(m.process(reading(10, 10)), [.left, .right])
        XCTAssertEqual(m.process(reading(30, 10)), [])
        XCTAssertEqual(m.process(reading(10, 10)), [.left])
    }

    func testUnknownLevelNeitherFiresNorRearms() {
        var m = LowBatteryMonitor()
        XCTAssertEqual(m.process(reading(10, nil)), [.left])
        XCTAssertEqual(m.process(reading(nil, nil)), [])
        XCTAssertEqual(m.process(reading(10, nil)), [])
    }

    func testLeftZeroFires() {
        var m = LowBatteryMonitor()
        XCTAssertEqual(m.process(reading(0, nil)), [.left])
    }

    func testNotificationText() {
        XCTAssertEqual(LowBatteryMonitor.title, "Keyboard battery low")
        XCTAssertEqual(LowBatteryMonitor.body(half: .right, level: 18), "Right half at 18% — time to charge.")
        XCTAssertEqual(LowBatteryMonitor.body(half: .left, level: 5), "Left half at 5% — time to charge.")
    }
}

final class FormatterTests: XCTestCase {
    private func ago(_ s: TimeInterval) -> String {
        relativeAge(from: t0, now: t0.addingTimeInterval(s))
    }

    func testRelativeAge() {
        XCTAssertEqual(ago(0), "just now")
        XCTAssertEqual(ago(-5), "just now")
        XCTAssertEqual(ago(59), "just now")
        XCTAssertEqual(ago(60), "1 min ago")
        XCTAssertEqual(ago(119), "1 min ago")
        XCTAssertEqual(ago(180), "3 min ago")
        XCTAssertEqual(ago(59 * 60), "59 min ago")
        XCTAssertEqual(ago(3600), "1 h ago")
        XCTAssertEqual(ago(2 * 3600 + 100), "2 h ago")
        XCTAssertEqual(ago(48 * 3600), "2 d ago")
    }

    private func reading(_ l: Int?, _ r: Int?, reported: Bool = true) -> BatteryReading {
        BatteryReading(left: l, right: r, rightReported: reported, timestamp: t0)
    }
    private let now = t0.addingTimeInterval(180)

    func testTooltipConnected() {
        XCTAssertEqual(TooltipFormatter.tooltip(connection: .connected, reading: reading(91, 85), now: now),
                       "Left 91% · Right 85%\nUpdated 3 min ago")
    }

    func testTooltipMissingHalf() {
        XCTAssertEqual(TooltipFormatter.tooltip(connection: .connected, reading: reading(91, nil, reported: false), now: now),
                       "Left 91% · Right —\nUpdated 3 min ago")
        XCTAssertEqual(TooltipFormatter.tooltip(connection: .connected, reading: reading(nil, 5), now: now),
                       "Left — · Right 5%\nUpdated 3 min ago")
    }

    func testTooltipConnectedNoReadingYet() {
        XCTAssertEqual(TooltipFormatter.tooltip(connection: .connected, reading: nil, now: now), "Reading battery…")
    }

    func testTooltipNotConnected() {
        XCTAssertEqual(TooltipFormatter.tooltip(connection: .notConnected, reading: nil, now: now),
                       "Keyboard not connected")
        XCTAssertEqual(TooltipFormatter.tooltip(connection: .notConnected, reading: reading(91, 85), now: now),
                       "Keyboard not connected\nLeft 91% · Right 85%\nUpdated 3 min ago")
    }

    func testTooltipBluetoothOffAndDenied() {
        XCTAssertEqual(TooltipFormatter.tooltip(connection: .bluetoothOff, reading: reading(91, 85), now: now),
                       "Bluetooth is off")
        XCTAssertEqual(TooltipFormatter.tooltip(connection: .permissionDenied, reading: nil, now: now),
                       "Bluetooth permission needed (System Settings › Privacy & Security › Bluetooth)")
    }

    func testMenuReported() {
        let m = TooltipFormatter.menu(reading: reading(91, 85), now: now)
        XCTAssertEqual(m.left, "Left half    91%")
        XCTAssertEqual(m.right, "Right half    85%")
        XCTAssertNil(m.rightHint)
        XCTAssertEqual(m.updated, "Updated 3 min ago")
    }

    func testMenuRightNotReported() {
        let m = TooltipFormatter.menu(reading: reading(91, nil, reported: false), now: now)
        XCTAssertEqual(m.right, "Right half    not reported")
        XCTAssertEqual(m.rightHint, "Flash left half with battery proxy, then re-pair")
    }

    func testMenuRightReportedButZero() {
        let m = TooltipFormatter.menu(reading: reading(91, nil, reported: true), now: now)
        XCTAssertEqual(m.right, "Right half    —")
        XCTAssertNil(m.rightHint)
    }

    func testMenuNoReading() {
        let m = TooltipFormatter.menu(reading: nil, now: now)
        XCTAssertEqual(m.left, "Left half    —")
        XCTAssertEqual(m.right, "Right half    —")
        XCTAssertNil(m.rightHint)
        XCTAssertEqual(m.updated, "Not updated yet")
    }
}

final class IconStateTests: XCTestCase {
    private func reading(_ l: Int?, _ r: Int?) -> BatteryReading {
        BatteryReading(left: l, right: r, rightReported: true, timestamp: t0)
    }

    func testNormal() {
        XCTAssertEqual(IconState.make(connection: .connected, reading: reading(91, 85)), .normal)
        XCTAssertEqual(IconState.make(connection: .connected, reading: reading(20, nil)), .normal)
        XCTAssertEqual(IconState.make(connection: .connected, reading: nil), .normal)
    }

    func testLowAnyHalf() {
        XCTAssertEqual(IconState.make(connection: .connected, reading: reading(19, 85)), .low)
        XCTAssertEqual(IconState.make(connection: .connected, reading: reading(91, 5)), .low)
        XCTAssertEqual(IconState.make(connection: .connected, reading: reading(0, nil)), .low)
    }

    func testDimmedWhenNotConnectedOrBluetoothProblem() {
        for c in [ConnectionState.notConnected, .bluetoothOff, .permissionDenied] {
            XCTAssertEqual(IconState.make(connection: c, reading: reading(5, 5)), .dimmed)
            XCTAssertEqual(IconState.make(connection: c, reading: nil), .dimmed)
        }
    }
}
