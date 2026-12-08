import Foundation

/// Causal pocket pedestrian tracker used by the pocket conversation.
///
/// It mirrors the measured-walk scorer (`Tools/score_measured_walk.py`) but only uses past samples:
/// - The phone must be still for `settleSeconds` before tracking starts. That window sets the
///   vertical-acceleration bias, the noise floor and the phone heading reference.
/// - Steps are peaks in smoothed, gravity-aligned vertical acceleration, at least 0.30 s apart.
/// - Each step moves the listener `stride` metres along the walking heading.
///
/// Walking heading = world heading at settle − change in phone heading since settle.
/// Sign check (device, measured walk 3 Dec 2026): a right turn gave a negative phone-relative heading.
/// The world convention in `SpatialMath` is positive = right.
struct PocketTracker {
    struct Sample {
        let time: Double
        /// Core Motion attitude matrix, row major (maps reference axes into device axes).
        let rotation: [Double]
        let userAccelerationG: [Double]
        let rotationRate: [Double]
    }

    enum Phase: Equatable { case waitingForStillness, tracking }

    var settleSeconds = 1.0
    var stride = 0.50
    private(set) var phase = Phase.waitingForStillness
    private(set) var stepTimes: [Double] = []
    /// Metres, world x (right of the settle heading's frame is not assumed; this is world x) and z.
    private(set) var position: (x: Double, z: Double) = (0, 0)
    private(set) var settledAt: Double?
    private(set) var walkingHeading: Double = 0

    private var worldHeadingAtSettle: Double = 0
    private var stillStart: Double?
    private var stillWindow: [(vertical: Double, rotation: [Double])] = []
    private var headingAxis = 0
    private var phoneHeadingAtSettle = 0.0
    private var bias = 0.0
    /// Floor 0.09 g: tuned on ONE walk (3 Dec 2026). Genuine steps peaked ≥ 0.098 g; turning/stopping
    /// artefacts peaked ≤ 0.087 g. The margin is small, so treat this as provisional.
    static let thresholdFloor = 0.09
    private var threshold = PocketTracker.thresholdFloor
    private var recent: [(time: Double, vertical: Double)] = []
    private var smoothed: [(time: Double, value: Double)] = []
    private var lastPeak: (time: Double, value: Double)?
    private var pendingPeakCommitted = true

    /// - Parameters:
    ///   - origin: listener position (world x, z) when the phone was pocketed.
    ///   - worldHeading: world heading (radians, positive = right) that the body faces at settle.
    init(origin: (x: Double, z: Double) = (0, 0), worldHeading: Double = 0, stride: Double = 0.50) {
        position = origin
        worldHeadingAtSettle = worldHeading
        walkingHeading = worldHeading
        self.stride = stride
    }

    /// Update the world heading the body faces at settle, before tracking starts.
    mutating func setWorldHeadingAtSettle(_ heading: Double) {
        guard phase == .waitingForStillness else { return }
        worldHeadingAtSettle = heading
        walkingHeading = heading
    }

    static func vertical(_ s: Sample) -> Double {
        // Reference-frame z of the device acceleration: column 2 of the attitude matrix.
        let m = s.rotation, a = s.userAccelerationG
        return m[2] * a[0] + m[5] * a[1] + m[8] * a[2]
    }

    static func isStill(_ s: Sample) -> Bool {
        let a = s.userAccelerationG, r = s.rotationRate
        return (a[0] * a[0] + a[1] * a[1] + a[2] * a[2]).squareRoot() <= 0.08 &&
            (r[0] * r[0] + r[1] * r[1] + r[2] * r[2]).squareRoot() <= 0.25
    }

    /// Returns true when a new step was committed by this sample.
    @discardableResult
    mutating func add(_ s: Sample) -> Bool {
        guard s.rotation.count == 9, s.userAccelerationG.count == 3, s.rotationRate.count == 3 else { return false }
        switch phase {
        case .waitingForStillness:
            if Self.isStill(s) {
                if stillStart == nil { stillStart = s.time; stillWindow = [] }
                stillWindow.append((Self.vertical(s), s.rotation))
                if let start = stillStart, s.time - start >= settleSeconds, stillWindow.count >= 8 {
                    settle(at: s.time)
                }
            } else {
                stillStart = nil
                stillWindow = []
            }
            return false
        case .tracking:
            return track(s)
        }
    }

    private mutating func settle(at time: Double) {
        let verticals = stillWindow.map(\.vertical).sorted()
        bias = verticals[verticals.count / 2]
        let deviations = stillWindow.map { abs($0.vertical - bias) }.sorted()
        threshold = max(Self.thresholdFloor, 6 * deviations[deviations.count / 2])
        var axes = [(0.0, 0.0), (0.0, 0.0), (0.0, 0.0)]
        for (_, m) in stillWindow {
            for i in 0..<3 { axes[i].0 += m[3 * i]; axes[i].1 += m[3 * i + 1] }
        }
        headingAxis = (0..<3).max { hypot(axes[$0].0, axes[$0].1) < hypot(axes[$1].0, axes[$1].1) }!
        phoneHeadingAtSettle = atan2(axes[headingAxis].1, axes[headingAxis].0)
        settledAt = time
        phase = .tracking
        stillWindow = []
    }

    /// Phone heading change since settle, positive = left (scorer convention). Nil if the axis is too tilted.
    func phoneRelativeHeading(_ rotation: [Double]) -> Double? {
        let x = rotation[3 * headingAxis], y = rotation[3 * headingAxis + 1]
        guard hypot(x, y) >= 0.2 else { return nil }
        let delta = atan2(y, x) - phoneHeadingAtSettle
        return atan2(sin(delta), cos(delta))
    }

    private mutating func track(_ s: Sample) -> Bool {
        if let relative = phoneRelativeHeading(s.rotation) {
            let world = worldHeadingAtSettle - relative
            walkingHeading = atan2(sin(world), cos(world))
        }
        recent.append((s.time, Self.vertical(s) - bias))
        if recent.count > 5 { recent.removeFirst() }
        guard recent.count == 5 else { return false }
        // Centred five-sample mean, evaluated two samples late (≈40 ms at 50 Hz).
        let centre = recent[2]
        smoothed.append((centre.time, recent.map(\.vertical).reduce(0, +) / 5))
        if smoothed.count > 3 { smoothed.removeFirst() }
        guard smoothed.count == 3 else { return false }
        let (before, peak, after) = (smoothed[0], smoothed[1], smoothed[2])
        var committed = false
        // A pending peak is final once 0.30 s has passed without a larger neighbour.
        if let last = lastPeak, !pendingPeakCommitted, peak.time - last.time >= 0.30 {
            commitStep(at: last.time); pendingPeakCommitted = true; committed = true
        }
        guard peak.value >= threshold, before.value < peak.value, peak.value >= after.value else { return committed }
        if let last = lastPeak, peak.time - last.time < 0.30 {
            if !pendingPeakCommitted, peak.value > last.value { lastPeak = (peak.time, peak.value) }
            return committed
        }
        lastPeak = (peak.time, peak.value)
        pendingPeakCommitted = false
        return committed
    }

    private mutating func commitStep(at time: Double) {
        stepTimes.append(time)
        position.x += stride * sin(walkingHeading)
        position.z -= stride * cos(walkingHeading)
    }

    /// Moves the tracked position (build 19: snap to a figurine when it greets you). Heading is unchanged.
    mutating func reposition(x: Double, z: Double) { position = (x, z) }

    /// Commit a pending step (call at the end of a replay).
    mutating func flush() {
        if let last = lastPeak, !pendingPeakCommitted { commitStep(at: last.time); pendingPeakCommitted = true }
    }
}

/// Tracks how old the newest AirPods orientation is. The renderer holds the last pose, so the age is
/// how stale the rendered head direction can be.
struct MotionFreshness {
    private(set) var lastSample: Double?
    private(set) var largestGap = 0.0
    private(set) var samples = 0
    private(set) var gapsOver = [Double: Int]()
    let thresholds: [Double] = [0.1, 0.2, 0.4, 1.0]

    mutating func add(time: Double) {
        if let last = lastSample, time > last {
            let gap = time - last
            largestGap = max(largestGap, gap)
            for t in thresholds where gap > t { gapsOver[t, default: 0] += 1 }
        }
        lastSample = time
        samples += 1
    }

    func age(at time: Double) -> Double? { lastSample.map { max(0, time - $0) } }
}

/// The AirPods conversation route is judged by channel count and high-quality recording, not by port name:
/// on build 11 the working route reported port `BluetoothHFP` with two output channels.
enum StereoGate {
    static func passes(outputChannels: Int, highQualityRecordingEnabled: Bool) -> Bool {
        outputChannels >= 2 && highQualityRecordingEnabled
    }

    /// Replays the gate from an export's event log: every reported channel count must be ≥ 2,
    /// and high-quality recording must be reported enabled at least once and never disabled.
    static func passes(events: [String]) -> Bool {
        var sawChannels = false, sawEnabled = false
        for name in events {
            if let range = name.range(of: "Output channels: ") {
                let count = Int(name[range.upperBound...].prefix { $0.isNumber }) ?? 0
                if count < 2 { return false }
                sawChannels = true
            }
            if name.contains("High-quality recording supported: true; enabled: true") { sawEnabled = true }
            if name.contains("enabled: false") { return false }
        }
        return sawChannels && sawEnabled
    }
}
