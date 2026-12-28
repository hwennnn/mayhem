import Foundation

public struct ProbeSchedule: Equatable, Sendable {
    public static let fastDelay: TimeInterval = 1
    public static let slowDelay: TimeInterval = 6
    public static let fastWindow: TimeInterval = 60
    public static let pickerLinger: TimeInterval = 3

    public struct Input: Equatable, Sendable {
        public var inGame: Bool
        public var previousLevel: Int?
        public var level: Int
        public var secondsSincePicker: TimeInterval?
        public var manualRequest: Bool

        public init(inGame: Bool, previousLevel: Int?, level: Int, secondsSincePicker: TimeInterval?, manualRequest: Bool = false) {
            self.inGame = inGame
            self.previousLevel = previousLevel
            self.level = level
            self.secondsSincePicker = secondsSincePicker
            self.manualRequest = manualRequest
        }
    }

    public let pickLevels: Set<Int>
    private var fastUntil: TimeInterval?

    public init(pickLevels: [Int]) {
        self.pickLevels = Set(pickLevels)
    }

    public mutating func nextDelay(_ input: Input, now: TimeInterval) -> TimeInterval? {
        guard input.inGame else {
            fastUntil = nil
            return nil
        }
        if input.manualRequest || startsFastWindow(from: input.previousLevel, to: input.level) {
            fastUntil = now + Self.fastWindow
        }
        if let seen = input.secondsSincePicker, seen < Self.pickerLinger {
            return Self.fastDelay
        }
        if let fastUntil, now < fastUntil {
            return Self.fastDelay
        }
        return Self.slowDelay
    }

    private func startsFastWindow(from previous: Int?, to level: Int) -> Bool {
        guard let previous else { return true }
        return level > previous && pickLevels.contains { $0 > previous && $0 <= level }
    }
}
