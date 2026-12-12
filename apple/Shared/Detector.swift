import Foundation

enum Method: String, CaseIterable {
    case head = "Head tilt", palm = "Palm swipe"
}

struct Detector {
    var method: Method
    var degrees: Double
    private(set) var hint = "Center yourself"
    private var last = -Double.infinity
    private var center: Double?
    private var samples: [(time: Double, x: Double, y: Double)] = []
    private var reset = false
    private var neutral = 0
    private var sign = 0
    private var candidate = 0
    private var origin = 0.5
    private var peak = 0.5
    private var rest: Double?
    private var missing = 0

    init(_ method: Method, _ degrees: Double) {
        self.method = method
        self.degrees = min(25, max(3, degrees))
    }

    // Positive means the reader's right. Only return a turn after fresh samples.
    mutating func push(_ value: Double?, y: Double = 0, time: Double) -> Int {
        guard time.isFinite, time > last else { return 0 }
        if time - last > 0.3 {
            candidate = 0
            samples.removeAll()
            rest = nil
            neutral = 0
            missing = 0
        }
        last = time
        guard let x = value, x.isFinite, y.isFinite else {
            candidate = 0
            samples.removeAll()
            rest = nil
            neutral = 0
            missing += 1
            if method == .palm && missing >= 2 { reset = false }
            hint = method == .head ? "Show face" : "Show palm"
            return 0
        }
        missing = 0
        if method == .head {
            guard let center else {
                hint = "Look straight ahead"
                samples.append((time, x, 0))
                samples.removeAll { time - $0.time > 0.8 }
                if samples.count >= 4, time - samples[0].time >= 0.25 {
                    let rolls = samples.map { $0.x }.sorted()
                    if rolls.last! - rolls.first! <= 5 {
                        self.center = rolls[rolls.count / 2]
                        samples.removeAll()
                        hint = "Tilt ready"
                    }
                }
                return 0
            }
            let delta = x - center
            if reset {
                neutral = abs(delta) <= min(5, degrees * 0.4) ? neutral + 1 : 0
                if neutral >= 2 {
                    reset = false
                    samples.removeAll()
                    hint = "Tilt ready"
                } else { hint = "Center head" }
                return 0
            }
            hint = "Tilt ready"
            let prior = samples.last?.x ?? 0
            if delta * Double(candidate) >= degrees * 0.8 {
                sign = candidate
                candidate = 0
                return turn()
            }
            candidate = abs(delta) >= degrees && abs(delta - prior) <= 14 ? (delta > 0 ? 1 : -1) : 0
            samples = [(time, delta, 0)]
            return 0
        }

        if reset {
            hint = "Center or lower hand"
            if (x - peak) * Double(sign) > 0 { peak = x }
            let returned = (peak - x) * Double(sign) >= 0.045
            let near = min(abs(x - origin), abs(x - 0.5)) <= 0.06
            if returned && near {
                if let rest, abs(x - rest) <= 0.009 { reset = false }
                rest = x
            } else { rest = nil }
            if reset { return 0 }
        }
        hint = "Palm ready"
        samples.removeAll { time - $0.time > 0.65 }
        if let prev = samples.last, let first = samples.first,
           abs(x - prev.x) > 0.035, abs(prev.x - first.x) < 0.035,
           samples.allSatisfy({ abs($0.x - first.x) < 0.035 && abs($0.y - first.y) < 0.035 }) {
            samples = [prev]
        }
        samples.append((time, x, y))
        guard samples.count >= 3 else { return 0 }
        let first = samples[0], prev = samples[samples.count - 2]
        let dx = x - first.x, dt = time - first.time
        let ys = samples.map { $0.y }
        guard dt >= 0.05, abs(dx) + 1e-9 >= (dt <= 0.18 ? 0.10 : 0.14),
              abs(dx) > 1.35 * (ys.max()! - ys.min()!), dx * (x - prev.x) > 0,
              abs(x - prev.x) >= 0.14 * (time - prev.time) else { return 0 }
        let steps = zip(samples, samples.dropFirst()).map { $1.x - $0.x }.filter { abs($0) >= 0.01 }
        let agreeing = steps.filter { $0 * dx > 0 }.map { abs($0) }
        guard agreeing.count >= 2, agreeing.count * 100 >= steps.count * 67,
              agreeing.max()! <= agreeing.reduce(0, +) * 0.8 else { return 0 }
        origin = first.x
        peak = x
        sign = dx > 0 ? 1 : -1
        return turn()
    }

    private mutating func turn() -> Int {
        samples.removeAll()
        neutral = 0
        rest = nil
        reset = true
        hint = method == .head ? "Center head" : "Center or lower hand"
        return sign
    }
}
