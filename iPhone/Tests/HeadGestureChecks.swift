import Foundation

// Build 74: the nod and head-shake detector (HeadGesture.swift), offline on the Mac.
// 1. Synthetic nods and shakes, with the head upright and tilted, are caught; turning to look, and walking sway, are not.
// 2. Replayed on every archived test C export's AirPods motion (people walking and talking, nobody asked to nod),
//    false gestures stay rare. Usage: head-gesture-checks <Portfolio folder>
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1 }; print((ok ? "  ok   " : "  FAIL ") + message) }

/// Rotation about a unit axis, as a rate vector in the device frame.
func scaled(_ v: [Double], _ k: Double) -> [Double] { v.map { $0 * k } }
func run(_ samples: [(t: Double, g: [Double], w: [Double])]) -> [HeadGestureDetector.Gesture] {
    var d = HeadGestureDetector(); var out: [HeadGestureDetector.Gesture] = []
    for s in samples { if let g = d.add(time: s.t, gravity: s.g, rotation: s.w) { out.append(g) } }
    return out
}
/// A head movement: `profile(t)` rad/s about `axis`, 50 Hz, for `seconds`.
func movement(gravity: [Double], axis: [Double], seconds: Double, start: Double = 0, _ profile: (Double) -> Double) -> [(t: Double, g: [Double], w: [Double])] {
    stride(from: 0.0, to: seconds, by: 0.02).map { t in (start + t, gravity, scaled(axis, profile(t))) }
}
let upright = [0.0, -1.0, 0.0]                       // gravity along −y: x is the ear-to-ear axis, y up
let tilted = [0.0, -0.94, -0.34]                     // head tipped forward about 20°
let earAxis = [1.0, 0.0, 0.0]
func gravityAxis(_ g: [Double]) -> [Double] { let n = (g[0]*g[0] + g[1]*g[1] + g[2]*g[2]).squareRoot(); return g.map { -$0 / n } }

@main
struct HeadGestureChecks {
    static func main() {
        for (name, g) in [("upright", upright), ("tilted forward", tilted)] {
            // A nod: down and back up in 0.5 s, peak 2.2 rad/s (a real nod is about 20° each way).
            let nod = movement(gravity: g, axis: earAxis, seconds: 0.5) { 2.2 * sin(2 * .pi * $0 / 0.5) }
            let found = run(nod)
            check(found.count == 1 && found[0].kind == .nod, "one nod caught (head \(name))")
            // A shake: left-right-left-right in 0.8 s about gravity, peak 2.5 rad/s.
            let shake = movement(gravity: g, axis: gravityAxis(g), seconds: 0.8) { 2.5 * sin(2 * .pi * $0 / 0.4) }
            let shook = run(shake)
            check(shook.count == 1 && shook[0].kind == .shake, "one head shake caught (head \(name))")
            // Turning to look at something: one sweep about gravity, 3 rad/s, no swing back.
            let turn = movement(gravity: g, axis: gravityAxis(g), seconds: 0.6) { 3 * sin(.pi * $0 / 0.6) }
            check(run(turn).isEmpty, "a single head turn is no gesture (head \(name))")
        }
        // Walking sway: about 2 Hz, 0.6 rad/s about each axis: below the thresholds.
        let sway = stride(from: 0.0, to: 20, by: 0.02).map { t in (t, upright, [0.6 * sin(2 * .pi * 2 * t), 0.5 * sin(2 * .pi * 1 * t), 0.3 * sin(2 * .pi * 2 * t)]) }
        check(run(sway).isEmpty, "20 s of walking sway: no gesture")
        // Two nods 0.4 s apart count once (one per second).
        let double = movement(gravity: upright, axis: earAxis, seconds: 1.0) { 2.2 * sin(2 * .pi * $0 / 0.5) }
        check(run(double).count == 1, "a double nod counts once")

        // Archived exports.
        let folder = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Portfolio"
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { $0.hasPrefix("pocket-conversation-testC-run") && $0.hasSuffix(".json") }.sorted()
        var hours = 0.0, nods = 0, shakes = 0
        for file in files {
            guard let data = FileManager.default.contents(atPath: folder + "/" + file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let records = json["records"] as? [[String: Any]] else { continue }
            let head = records.filter { $0["stream"] as? String == "headphones" }.compactMap { r -> (t: Double, g: [Double], w: [Double])? in
                guard let t = r["sampleTime"] as? Double, let g = r["gravityG"] as? [Double], let w = r["rotationRateRadiansPerSecond"] as? [Double] else { return nil }
                return (t, g, w)
            }.sorted { $0.t < $1.t }
            guard head.count >= 100 else { continue }
            let found = run(head)
            // Build 76 on: nods were asked for (demo v4), so these runs check that the replay finds what the phone logged.
            if let logged = json["gestures"] as? [[String: Any]], (Int(json["build"] as? String ?? "") ?? (json["build"] as? Int ?? 0)) >= 76 {
                check(found.count == logged.count, "\(file): the replay finds the \(logged.count) gesture(s) the phone logged (found \(found.count))")
                continue
            }
            hours += (head.last!.t - head.first!.t) / 3600
            nods += found.filter { $0.kind == .nod }.count; shakes += found.filter { $0.kind == .shake }.count
        }
        print(String(format: "  replay: %d exports (nod-free ones counted), %.2f h of AirPods motion, %d nod(s), %d shake(s) found (nobody was asked to nod)", files.count, hours, nods, shakes))
        if files.isEmpty {
            print("  replay: no recorded sessions in \(folder), skipped")
        } else {
            check(hours > 1, "archived AirPods motion found")
            check(Double(nods) <= max(2, hours * 1.5) && Double(shakes) <= max(2, hours * 1.5), "false nods and shakes stay rare in the archived walks (at most 1.5 per hour each)")
        }

        if failures == 0 { print("Passed: nod and head-shake detection.") }
        else { print("\(failures) head gesture check(s) failed."); exit(1) }
    }
}
