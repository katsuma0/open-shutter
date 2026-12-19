import Foundation

/// When to say the battery is running low: once as the level falls to 20% and once at 10%, never while the phone
/// charges. A recording or a long exposure drains it fast, and a word before it runs out leaves time to plug in or
/// finish the shot.
public struct BatteryWarning: Sendable {
    /// The levels that speak, in percent, highest first.
    public static let levels = [20, 10]

    /// How far the level has to climb back over a threshold before that one can speak again, so a reading that
    /// wobbles between 20% and 21% says it once.
    static let rearmMargin = 5

    private var lastPercent: Int?
    private var spoken: Set<Int> = []

    public init() {}

    /// Takes a reading and returns the level to announce, if this reading fell to one. `level` is 0...1 as UIDevice
    /// gives it, negative while unknown. The first reading only sets where the level starts: a camera opened at 15%
    /// has nothing new to say until it reaches 10%. A fall past both levels at once says the lower one.
    public mutating func update(level: Double, isCharging: Bool) -> Int? {
        guard level.isFinite, level >= 0 else { return nil }
        let percent = Formatting.clampedInt((min(level, 1) * 100).rounded())
        let previous = lastPercent
        lastPercent = percent
        spoken = spoken.filter { percent < $0 + Self.rearmMargin }
        guard !isCharging, let previous else { return nil }
        let reached = Self.levels.filter { previous > $0 && percent <= $0 && !spoken.contains($0) }
        guard let lowest = reached.min() else { return nil }
        spoken.formUnion(reached)
        return lowest
    }

    /// For monitoring that starts again after a stop: the next reading only sets where the level starts, and a level
    /// already said stays said until the battery climbs clear of it.
    public mutating func restart() {
        lastPercent = nil
    }
}
