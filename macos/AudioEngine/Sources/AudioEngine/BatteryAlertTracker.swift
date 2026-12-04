import Foundation

/// Pure state machine for low-battery earbud/case spoken warnings (<= 15% not charging, re-arms > 30%).
public struct BatteryAlertTracker: Equatable, Sendable {
    public struct PartReading: Equatable, Sendable {
        public let level: Int
        public let isCharging: Bool
        public init(level: Int, isCharging: Bool) {
            self.level = level
            self.isCharging = isCharging
        }
    }

    private var warnedLeft = false
    private var warnedRight = false
    private var warnedCase = false

    public init() {}

    /// Evaluates current battery levels and returns any newly triggered spoken warning lines.
    public mutating func evaluate(
        left: PartReading?,
        right: PartReading?,
        caseUnit: PartReading?
    ) -> [String] {
        var warnings: [String] = []
        if let msg = check(part: left, label: "Left bud", warned: &warnedLeft) { warnings.append(msg) }
        if let msg = check(part: right, label: "Right bud", warned: &warnedRight) { warnings.append(msg) }
        if let msg = check(part: caseUnit, label: "Case", warned: &warnedCase) { warnings.append(msg) }
        return warnings
    }

    public static func isLow(left: PartReading?, right: PartReading?, caseUnit: PartReading?) -> Bool {
        for part in [left, right, caseUnit].compactMap({ $0 }) {
            if part.level <= 15 && !part.isCharging { return true }
        }
        return false
    }

    private func check(part: PartReading?, label: String, warned: inout Bool) -> String? {
        guard let part else { return nil }
        if part.level > 30 {
            warned = false
            return nil
        }
        if part.level <= 15 && !part.isCharging && !warned {
            warned = true
            return "\(label) at \(part.level) percent."
        }
        return nil
    }
}
