import Foundation

public enum Half: Sendable, Equatable {
    case left, right

    public var name: String { self == .left ? "Left" : "Right" }
}

public struct BatteryReading: Equatable, Sendable {
    public var left: Int?
    public var right: Int?
    /// True when the keyboard exposes a "Peripheral 0" characteristic (even if it reads 0).
    public var rightReported: Bool
    public var timestamp: Date

    public init(left: Int?, right: Int?, rightReported: Bool, timestamp: Date) {
        self.left = left
        self.right = right
        self.rightReported = rightReported
        self.timestamp = timestamp
    }

    public func level(of half: Half) -> Int? { half == .left ? left : right }
}

/// Labels raw 0x2A19 characteristics: no 0x2901 description = left (central),
/// "Peripheral 0" = right. Unknown labels are ignored; values above 100 are rejected;
/// a right value of 0 means "no reading yet" (ZMK reports 0 before it hears from the right half).
public func labelHalves(
    characteristics: [(description: String?, value: UInt8)],
    timestamp: Date = Date()
) -> BatteryReading {
    var left: Int?
    var seenLeft = false
    var right: Int?
    var rightReported = false

    for c in characteristics {
        let desc = (c.description ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        let level: Int? = c.value <= 100 ? Int(c.value) : nil
        if desc.isEmpty {
            if !seenLeft {
                seenLeft = true
                left = level
            }
        } else if desc == "Peripheral 0", !rightReported {
            rightReported = true
            right = (level == 0) ? nil : level
        }
    }
    return BatteryReading(left: left, right: right, rightReported: rightReported, timestamp: timestamp)
}

public struct LowBatteryMonitor: Sendable {
    public static let threshold = 20
    public static let rearmLevel = 25
    public static let title = "Keyboard battery low"

    private var armedLeft = true
    private var armedRight = true

    public init() {}

    public static func body(half: Half, level: Int) -> String {
        "\(half.name) half at \(level)% — time to charge."
    }

    /// Returns the halves that should notify for this reading.
    public mutating func process(_ reading: BatteryReading) -> [Half] {
        var result: [Half] = []
        for half in [Half.left, .right] {
            guard let level = reading.level(of: half) else { continue }
            var armed = half == .left ? armedLeft : armedRight
            if armed, level < Self.threshold {
                result.append(half)
                armed = false
            } else if !armed, level >= Self.rearmLevel {
                armed = true
            }
            if half == .left { armedLeft = armed } else { armedRight = armed }
        }
        return result
    }
}

public enum ConnectionState: Sendable, Equatable {
    case connected, notConnected, bluetoothOff, permissionDenied
}

public enum IconState: Sendable, Equatable {
    case normal, low, dimmed

    public static func make(connection: ConnectionState, reading: BatteryReading?) -> IconState {
        guard connection == .connected else { return .dimmed }
        if let r = reading, [r.left, r.right].contains(where: { ($0 ?? 100) < LowBatteryMonitor.threshold }) {
            return .low
        }
        return .normal
    }
}

public func relativeAge(from: Date, now: Date) -> String {
    let s = max(0, now.timeIntervalSince(from))
    if s < 60 { return "just now" }
    let minutes = Int(s / 60)
    if minutes < 60 { return "\(minutes) min ago" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours) h ago" }
    return "\(hours / 24) d ago"
}

public struct MenuText: Equatable, Sendable {
    public var left: String
    public var right: String
    public var rightHint: String?
    public var updated: String
}

public enum TooltipFormatter {
    private static func pct(_ v: Int?) -> String { v.map { "\($0)%" } ?? "—" }

    private static func levels(_ r: BatteryReading, now: Date) -> String {
        "Left \(pct(r.left)) · Right \(pct(r.right))\nUpdated \(relativeAge(from: r.timestamp, now: now))"
    }

    public static func tooltip(connection: ConnectionState, reading: BatteryReading?, now: Date) -> String {
        switch connection {
        case .bluetoothOff:
            return "Bluetooth is off"
        case .permissionDenied:
            return "Bluetooth permission needed (System Settings › Privacy & Security › Bluetooth)"
        case .notConnected:
            guard let r = reading else { return "Keyboard not connected" }
            return "Keyboard not connected\n" + levels(r, now: now)
        case .connected:
            guard let r = reading else { return "Reading battery…" }
            return levels(r, now: now)
        }
    }

    public static func menu(reading: BatteryReading?, now: Date) -> MenuText {
        guard let r = reading else {
            return MenuText(left: "Left half    —", right: "Right half    —", rightHint: nil, updated: "Not updated yet")
        }
        let right: String
        var hint: String?
        if !r.rightReported {
            right = "Right half    not reported"
            hint = "Flash left half with battery proxy, then re-pair"
        } else {
            right = "Right half    \(pct(r.right))"
        }
        return MenuText(
            left: "Left half    \(pct(r.left))",
            right: right,
            rightHint: hint,
            updated: "Updated \(relativeAge(from: r.timestamp, now: now))"
        )
    }
}
