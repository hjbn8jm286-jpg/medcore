/// Counts transitions out of the app during one exam.
public struct ExamFocus: Sendable {
    public private(set) var departures = 0
    private var away = false
    public init() {}
    public var ended: Bool { departures >= 2 }
    public mutating func didActivate() { away = false }
    public mutating func didResign() {
        guard !away, !ended else { return }
        away = true
        departures += 1
    }
}
