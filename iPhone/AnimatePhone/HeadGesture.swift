import Foundation

/// Build 74: nods and head shakes from the AirPods' head motion. Pure (no CoreMotion), so the checks on the Mac can
/// replay archived exports through it.
///
/// Nod: the rotation rate about the head's left-right axis (the AirPods' x axis made level by removing its gravity
/// component) peaks at 1.4 rad/s or more, and within 0.6 s swings back the other way at 1.0 rad/s or more, while the
/// turning rate about gravity stays below 0.6 of the peak. One nod per second at most.
/// Shake: the turning rate about gravity reaches 1.5 rad/s or more three times with alternating direction within
/// 1.0 s. One shake per 1.5 s at most.
/// Thresholds chosen on 1.74 h of archived AirPods motion from test C (simulated: one false nod and one false shake);
/// whether real nods and shakes are caught is not yet measured.
struct HeadGestureDetector {
    enum Kind: String, Codable { case nod, shake }
    struct Gesture { let kind: Kind; let time: Double; let peakRadiansPerSecond: Double }

    static let nodPeak = 1.4, nodBack = 1.0, nodWindow = 0.6, nodOtherMax = 0.6, nodRefractory = 1.0
    static let shakePeak = 1.5, shakeWindow = 1.0, shakeRefractory = 1.5

    private var recent: [(t: Double, pitch: Double, yaw: Double)] = []
    private var lastNod = -Double.infinity, lastShake = -Double.infinity
    private var extremes: [(t: Double, sign: Double, size: Double)] = []

    /// The head's nodding rate and turning rate (rad/s) from one sample's gravity and rotation rate (device frame).
    static func rates(gravity g: [Double], rotation w: [Double]) -> (pitch: Double, yaw: Double)? {
        guard g.count == 3, w.count == 3 else { return nil }
        let gn = (g[0] * g[0] + g[1] * g[1] + g[2] * g[2]).squareRoot()
        guard gn > 0.2 else { return nil }
        let u = g.map { $0 / gn }
        let yaw = w[0] * u[0] + w[1] * u[1] + w[2] * u[2]
        var x = [1 - u[0] * u[0], -u[0] * u[1], -u[0] * u[2]]
        let xn = (x[0] * x[0] + x[1] * x[1] + x[2] * x[2]).squareRoot()
        guard xn > 0.2 else { return nil }
        x = x.map { $0 / xn }
        return (w[0] * x[0] + w[1] * x[1] + w[2] * x[2], yaw)
    }

    /// Feeds one sample (in time order); returns a gesture when one completes.
    mutating func add(time t: Double, gravity: [Double], rotation: [Double]) -> Gesture? {
        guard let r = Self.rates(gravity: gravity, rotation: rotation) else { return nil }
        if let last = recent.last, t < last.t { recent.removeAll(); extremes.removeAll() }   // clock went back
        recent.append((t, r.pitch, r.yaw))
        while let first = recent.first, t - first.t > Self.nodWindow + 0.1 { recent.removeFirst() }
        return nod(at: t, pitch: r.pitch) ?? shake(at: t, yaw: r.yaw)
    }

    private mutating func nod(at t: Double, pitch: Double) -> Gesture? {
        guard abs(pitch) >= Self.nodBack else { return nil }
        let s: Double = pitch > 0 ? 1 : -1
        guard let i = recent.firstIndex(where: { t - $0.t <= Self.nodWindow && $0.t - lastNod > Self.nodRefractory && -s * $0.pitch >= Self.nodPeak })
        else { return nil }
        let segment = recent[i...]
        let mw = segment.map { abs($0.pitch) }.max() ?? 0
        let mo = segment.map { abs($0.yaw) }.max() ?? 0
        guard mo <= Self.nodOtherMax * mw else { return nil }
        lastNod = recent[i].t
        return Gesture(kind: .nod, time: recent[i].t, peakRadiansPerSecond: mw)
    }

    private mutating func shake(at t: Double, yaw: Double) -> Gesture? {
        guard abs(yaw) >= Self.shakePeak else { return nil }
        let s: Double = yaw > 0 ? 1 : -1
        if let last = extremes.last, last.sign == s { return nil }
        extremes.append((t, s, abs(yaw)))
        extremes.removeAll { t - $0.t > Self.shakeWindow }
        guard extremes.count >= 3, t - lastShake > Self.shakeRefractory else { return nil }
        let start = extremes[0].t, peak = extremes.map(\.size).max() ?? 0
        lastShake = t; extremes.removeAll()
        return Gesture(kind: .shake, time: start, peakRadiansPerSecond: peak)
    }
}
