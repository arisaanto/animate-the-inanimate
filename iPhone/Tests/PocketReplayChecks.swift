import Foundation

// Replays archived Portfolio exports through the app's own PocketTracker and MotionFreshness code.
// Usage: pocket-replay-checks <Portfolio directory>
@main
enum PocketReplayChecks {
    struct Export {
        let origin: Double
        let phone: [PocketTracker.Sample]
        let headphoneTimes: [Double]
        let events: [String]
    }

    static func load(_ url: URL) throws -> Export {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let events = json["events"] as! [[String: Any]]
        let prompt = events.first { ($0["name"] as! String).hasPrefix("measured walk prompts started") }
        let origin = (prompt?["uptime"] as? Double) ?? (json["startUptime"] as! Double)
        var phone: [PocketTracker.Sample] = []
        var headphones: [Double] = []
        for record in json["records"] as! [[String: Any]] {
            let time = (record["deliveredUptime"] as! Double) - origin
            if record["stream"] as! String == "phone" {
                phone.append(.init(time: time, rotation: record["rotationMatrixRowMajor"] as! [Double],
                                   userAccelerationG: record["userAccelerationG"] as! [Double],
                                   rotationRate: record["rotationRateRadiansPerSecond"] as! [Double]))
            } else {
                headphones.append(record["sampleTime"] as! Double)
            }
        }
        return Export(origin: origin, phone: phone, headphoneTimes: headphones.sorted(),
                      events: events.map { $0["name"] as! String })
    }

    static func run(_ export: Export, until: Double = .infinity) -> (PocketTracker, [(Double, Double, Double)]) {
        var tracker = PocketTracker(origin: (0, 0), worldHeading: 0, stride: 0.50)
        var trace: [(Double, Double, Double)] = []
        for sample in export.phone where sample.time <= until {
            tracker.add(sample)
            trace.append((sample.time, tracker.position.x, tracker.position.z))
        }
        tracker.flush()
        return (tracker, trace)
    }

    static func freshness(_ export: Export) -> MotionFreshness {
        var monitor = MotionFreshness()
        export.headphoneTimes.forEach { monitor.add(time: $0) }
        return monitor
    }

    static func main() throws {
        var failures: [String] = []
        func check(_ ok: Bool, _ message: String) { if !ok { failures.append(message) }; print((ok ? "  ok   " : "  FAIL ") + message) }
        let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "../Portfolio")

        print("Measured walk, build 14 (device, 3 Dec 2026)")
        let walk = try load(directory.appendingPathComponent("pocket-measured-walk-build14-2026-12-03.json"))
        let (tracker, trace) = run(walk)
        let settle = tracker.settledAt ?? -1
        check(settle >= 4.0 && settle <= 7.0, String(format: "settles once pocketed (%.2f s; expected 4.0–7.0)", settle))
        let headTurnSteps = tracker.stepTimes.filter { $0 > settle && $0 <= 12.5 }.count
        check(headTurnSteps == 0, "no steps during head-only turns (\(headTurnSteps))")
        check((11...15).contains(tracker.stepTimes.count), "step count 11–15 (\(tracker.stepTimes.count))")
        func at(_ t: Double) -> (x: Double, z: Double) {
            let p = trace.last { $0.0 <= t }!; return (p.1, p.2)
        }
        // Forward is −z. Marks: B = (0, −1.5), C = (+1, −1.5). Stops measured from stillness, not a fixed schedule.
        let stops: [(String, Double, (Double, Double), Double)] = [
            ("B", 24, (0, -1.5), 0.6), ("C", 34, (1, -1.5), 0.8), ("B return", 44, (0, -1.5), 0.6), ("A return", 55.5, (0, 0), 0.8)]
        for (name, time, target, tolerance) in stops {
            let p = at(time)
            let error = hypot(p.x - target.0, p.z - target.1)
            check(error <= tolerance, String(format: "%@ at %.1f s: (%+.2f, %+.2f) m, error %.2f m (≤ %.1f m, about one stride)", name, time, p.x, -p.z, error, tolerance))
        }
        check(at(34).x > 0.5, "C is on the right-hand side")
        let walkFresh = freshness(walk)
        check(walkFresh.largestGap > 0.35 && walkFresh.largestGap < 0.45, String(format: "AirPods largest gap reproduced (%.3f s)", walkFresh.largestGap))

        print("High-quality AirPods route, build 11 (device, seated, 10 s)")
        let b11 = try load(directory.appendingPathComponent("pocket-airpods-high-quality-build11-2026-11-10.json"))
        let f11 = freshness(b11)
        check(abs(f11.largestGap - 0.2145) < 0.01, String(format: "AirPods largest gap 0.2145 s (%.4f)", f11.largestGap))
        let (t11, _) = run(b11)
        print("  note: seated run; tracker \(t11.settledAt == nil ? "never settled" : String(format: "settled at %.1f s", t11.settledAt!)), steps \(t11.stepTimes.map { String(format: "%.1f", $0) })")

        print("Microphone route failure, build 6 (device)")
        let b6 = try load(directory.appendingPathComponent("pocket-microphone-build6-failure-2026-11-10.json"))
        let f6 = freshness(b6)
        check(f6.largestGap > 1.0, String(format: "lost head tracking is flagged (gap %.2f s > 1 s)", f6.largestGap))

        print("Standard call route, build 10 (device): must fail the stereo gate")
        let b10 = try load(directory.appendingPathComponent("pocket-airpods-stereo-build10-2026-11-10.json"))
        check(StereoGate.passes(events: b10.events) == false, "build 10 fails (mono output)")
        check(StereoGate.passes(events: b11.events) == true, "build 11 passes (two channels, high-quality recording)")
        check(StereoGate.passes(events: walk.events) == true, "measured walk passes")

        print("Locked pocket conversation, build 15, test A (device, standing still, 3 Dec 2026)")
        let testA = try load(directory.appendingPathComponent("pocket-conversation-testA-build15-2026-12-03.json"))
        let (trackerA, _) = run(testA)
        let settleA = trackerA.settledAt ?? -1
        check(abs(settleA - 9.76) < 0.3, String(format: "settles where the app did (%.2f s; app 9.76 s)", settleA))
        let standingSteps = trackerA.stepTimes.filter { $0 < 56 }.count
        check(standingSteps == 0, "no steps while standing and talking, before the phone was taken out (\(standingSteps))")
        check(freshness(testA).largestGap < 0.05, String(format: "AirPods motion stayed at full rate (largest gap %.3f s)", freshness(testA).largestGap))
        check(StereoGate.passes(events: testA.events) == true, "test A passes the stereo gate throughout")

        print("Two-figurine walk, build 26, test C run 1 (device, 4 Dec 2026; stairs, sitting, drift to about 5 m)")
        let testC1 = try load(directory.appendingPathComponent("pocket-conversation-testC-run1-build26-2026-12-04.json"))
        let (trackerC1, _) = run(testC1)
        let settleC1 = trackerC1.settledAt ?? -1
        check(abs(settleC1 - 7.20) < 0.3, String(format: "settles where the app did (%.2f s; app 7.20 s)", settleC1))
        check(abs(trackerC1.stepTimes.count - 75) <= 3, "step count near the app's 75 (\(trackerC1.stepTimes.count))")
        let sittingSteps = trackerC1.stepTimes.filter { $0 > 127 && $0 < 186 }.count
        check(sittingSteps == 0, "no steps while sitting in the armchair for a minute (\(sittingSteps))")
        check(freshness(testC1).largestGap < 0.5, String(format: "AirPods motion gaps stay short (largest %.3f s)", freshness(testC1).largestGap))
        check(StereoGate.passes(events: testC1.events) == true, "test C run 1 passes the stereo gate throughout")

        print("Two-figurine walk, build 27, test C run 2 (device, 4 Dec 2026; stairs part-way, greetings by name, relocation)")
        let testC2 = try load(directory.appendingPathComponent("pocket-conversation-testC-run2-build27-2026-12-04.json"))
        let (trackerC2, _) = run(testC2)
        let settleC2 = trackerC2.settledAt ?? -1
        check(abs(settleC2 - 6.37) < 0.3, String(format: "settles where the app did (%.2f s; app 6.37 s)", settleC2))
        check(abs(trackerC2.stepTimes.count - 119) <= 4, "step count near the app's 119 (\(trackerC2.stepTimes.count))")
        let standingC2 = trackerC2.stepTimes.filter { $0 > 20 && $0 < 45 }.count
        check(standingC2 == 0, "no steps while standing at Alexander, 20–45 s (\(standingC2))")
        check(freshness(testC2).largestGap < 0.5, String(format: "AirPods motion gaps stay short (largest %.3f s)", freshness(testC2).largestGap))
        check(StereoGate.passes(events: testC2.events) == true, "test C run 2 passes the stereo gate throughout")

        print("Two-figurine walk, build 32, test C run 4 (device, 4 Dec 2026; full stairs, song, relocation, black screen)")
        let testC4 = try load(directory.appendingPathComponent("pocket-conversation-testC-run4-build32-2026-12-04.json"))
        let (trackerC4, _) = run(testC4)
        let settleC4 = trackerC4.settledAt ?? -1
        check(abs(settleC4 - 9.24) < 0.3, String(format: "settles where the app did (%.2f s; app 9.24 s)", settleC4))
        check(abs(trackerC4.stepTimes.count - 124) <= 4, "step count near the app's 124 (\(trackerC4.stepTimes.count))")
        check(freshness(testC4).largestGap < 0.5, String(format: "AirPods motion gaps stay short (largest %.3f s)", freshness(testC4).largestGap))
        check(StereoGate.passes(events: testC4.events) == true, "test C run 4 passes the stereo gate throughout")
        check(!testC4.events.contains { $0.hasPrefix("scene: background") }, "the black pocket screen kept the app in the foreground")

        print("Short standing chat, build 35, test C run 5 (device, 4 Dec 2026; ended early, name question)")
        let testC5 = try load(directory.appendingPathComponent("pocket-conversation-testC-run5-build35-2026-12-04.json"))
        let (trackerC5, _) = run(testC5)
        let settleC5 = trackerC5.settledAt ?? -1
        check(abs(settleC5 - 9.45) < 0.3, String(format: "settles where the app did (%.2f s; app 9.45 s)", settleC5))
        check(abs(trackerC5.stepTimes.count - 4) <= 2, "step count near the app's 4 (\(trackerC5.stepTimes.count))")
        check(StereoGate.passes(events: testC5.events) == true, "test C run 5 passes the stereo gate throughout")

        print("Two-figurine walk, build 38, test C run 6 (device, 4 Dec 2026; duets, guitar under Alexander, stairs)")
        let testC6 = try load(directory.appendingPathComponent("pocket-conversation-testC-run6-build38-2026-12-04.json"))
        let (trackerC6, _) = run(testC6)
        let settleC6 = trackerC6.settledAt ?? -1
        check(abs(settleC6 - 9.15) < 0.3, String(format: "settles where the app did (%.2f s; app 9.15 s)", settleC6))
        check(abs(trackerC6.stepTimes.count - 140) <= 5, "step count near the app's 140 (\(trackerC6.stepTimes.count))")
        check(StereoGate.passes(events: testC6.events) == true, "test C run 6 passes the stereo gate throughout")

        print("Two-figurine walk, build 40, test C run 7 (device, 4 Dec 2026; cut-ins, drift to 12 m after 130 s)")
        let testC7 = try load(directory.appendingPathComponent("pocket-conversation-testC-run7-build40-2026-12-04.json"))
        let (trackerC7, _) = run(testC7)
        let settleC7 = trackerC7.settledAt ?? -1
        check(abs(settleC7 - 9.24) < 0.3, String(format: "settles where the app did (%.2f s; app 9.24 s)", settleC7))
        check(abs(trackerC7.stepTimes.count - 98) <= 5, "step count near the app's 98 (\(trackerC7.stepTimes.count))")
        check(StereoGate.passes(events: testC7.events) == true, "test C run 7 passes the stereo gate throughout")

        print("Guided scene, build 41, test C run 8 (device, 4 Dec 2026; arrivals missed, distance cue too flat)")
        let testC8 = try load(directory.appendingPathComponent("pocket-conversation-testC-run8-build41-2026-12-04.json"))
        let (trackerC8, _) = run(testC8)
        let settleC8 = trackerC8.settledAt ?? -1
        check(abs(settleC8 - 7.12) < 0.3, String(format: "settles where the app did (%.2f s; app 7.12 s)", settleC8))
        check(abs(trackerC8.stepTimes.count - 78) <= 5, "step count near the app's 78 (\(trackerC8.stepTimes.count))")
        check(StereoGate.passes(events: testC8.events) == true, "test C run 8 passes the stereo gate throughout")

        print("Story beats, build 43, test C run 9 (device, 4 Dec 2026; position wandered over 13 m, ended early)")
        let testC9 = try load(directory.appendingPathComponent("pocket-conversation-testC-run9-build43-2026-12-04.json"))
        let (trackerC9, _) = run(testC9)
        let settleC9 = trackerC9.settledAt ?? -1
        check(abs(settleC9 - 7.84) < 0.3, String(format: "settles where the app did (%.2f s; app 7.84 s)", settleC9))
        check(abs(trackerC9.stepTimes.count - 151) <= 5, "step count near the app's 151 (\(trackerC9.stepTimes.count))")
        check(StereoGate.passes(events: testC9.events) == true, "test C run 9 passes the stereo gate throughout")

        print("Worn camera, build 44, test C run 10 (device, 4 Dec 2026; camera had the position 100%, ended early)")
        let testC10 = try load(directory.appendingPathComponent("pocket-conversation-testC-run10-build44-2026-12-04.json"))
        let (trackerC10, _) = run(testC10)
        let settleC10 = trackerC10.settledAt ?? -1
        check(abs(settleC10 - 9.27) < 0.3, String(format: "settles where the app did (%.2f s; app 9.27 s)", settleC10))
        check(abs(trackerC10.stepTimes.count - 5) <= 3, "step count near the app's 5 (\(trackerC10.stepTimes.count))")
        check(StereoGate.passes(events: testC10.events) == true, "test C run 10 passes the stereo gate throughout")
        check(testC10.events.contains { $0.hasPrefix("position source: camera 100%") }, "test C run 10 logged the camera holding the position throughout")

        print("Talk-over cut-in, build 46, test C run 11 (device, 4 Dec 2026; camera had the position 100%, ended early)")
        let testC11 = try load(directory.appendingPathComponent("pocket-conversation-testC-run11-build46-2026-12-04.json"))
        let (trackerC11, _) = run(testC11)
        let settleC11 = trackerC11.settledAt ?? -1
        check(abs(settleC11 - 10.18) < 0.3, String(format: "settles where the app did (%.2f s; app 10.18 s)", settleC11))
        check(abs(trackerC11.stepTimes.count - 16) <= 5, "step count near the app's 16 (\(trackerC11.stepTimes.count))")
        check(StereoGate.passes(events: testC11.events) == true, "test C run 11 passes the stereo gate throughout")
        check(testC11.events.contains { $0.hasPrefix("position source: camera 100%") }, "test C run 11 logged the camera holding the position throughout")

        print("Rotated camera world, build 47, test C run 12 (device, 4 Dec 2026; camera path about 55-73 degrees off the room)")
        let testC12 = try load(directory.appendingPathComponent("pocket-conversation-testC-run12-build47-2026-12-04.json"))
        let (trackerC12, _) = run(testC12)
        let settleC12 = trackerC12.settledAt ?? -1
        check(abs(settleC12 - 5.43) < 0.3, String(format: "settles where the app did (%.2f s; app 5.43 s)", settleC12))
        check(abs(trackerC12.stepTimes.count - 32) <= 5, "step count near the app's 32 (\(trackerC12.stepTimes.count))")
        check(StereoGate.passes(events: testC12.events) == true, "test C run 12 passes the stereo gate throughout")
        check(testC12.events.contains { $0.hasPrefix("camera tracking: limited (initializing)") }, "test C run 12 re-initialised at hand-over (the cause fixed in build 48)")

        print("Session kept running, build 48, test C run 13 (device, 4 Dec 2026; camera and room agree)")
        let testC13 = try load(directory.appendingPathComponent("pocket-conversation-testC-run13-build48-2026-12-04.json"))
        let (trackerC13, _) = run(testC13)
        let settleC13 = trackerC13.settledAt ?? -1
        check(abs(settleC13 - 5.10) < 0.3, String(format: "settles where the app did (%.2f s; app 5.10 s)", settleC13))
        check(abs(trackerC13.stepTimes.count - 94) <= 5, "step count near the app's 94 (\(trackerC13.stepTimes.count))")
        check(StereoGate.passes(events: testC13.events) == true, "test C run 13 passes the stereo gate throughout")
        check(!testC13.events.contains { $0.hasPrefix("camera tracking: limited (initializing)") }
              && testC13.events.contains { $0.hasPrefix("camera vs head direction while walking (whole run): median 9") },
              "test C run 13: no re-initialisation at hand-over, and camera and head direction agree (median 9 degrees)")

        print("Distance correction, build 50, test C run 14 (device, 4 Dec 2026; one ARKit restart mid-run)")
        let testC14 = try load(directory.appendingPathComponent("pocket-conversation-testC-run14-build50-2026-12-04.json"))
        let (trackerC14, _) = run(testC14)
        let settleC14 = trackerC14.settledAt ?? -1
        check(abs(settleC14 - 8.72) < 0.3, String(format: "settles where the app did (%.2f s; app 8.72 s)", settleC14))
        check(abs(trackerC14.stepTimes.count - 35) <= 5, "step count near the app's 35 (\(trackerC14.stepTimes.count))")
        check(StereoGate.passes(events: testC14.events) == true, "test C run 14 passes the stereo gate throughout")

        print("Leaving and stairs, build 51, test C run 15 (device, 4 Dec 2026; camera throughout)")
        let testC15 = try load(directory.appendingPathComponent("pocket-conversation-testC-run15-build51-2026-12-04.json"))
        let (trackerC15, _) = run(testC15)
        let settleC15 = trackerC15.settledAt ?? -1
        check(abs(settleC15 - 5.01) < 0.3, String(format: "settles where the app did (%.2f s; app 5.01 s)", settleC15))
        check(abs(trackerC15.stepTimes.count - 42) <= 5, "step count near the app's 42 (\(trackerC15.stepTimes.count))")
        check(StereoGate.passes(events: testC15.events) == true, "test C run 15 passes the stereo gate throughout")

        print("Where is he and the bathroom walk, build 56, test C run 18 (device, 4 Dec 2026; camera throughout)")
        let testC18 = try load(directory.appendingPathComponent("pocket-conversation-testC-run18-build56-2026-12-04.json"))
        let (trackerC18, _) = run(testC18)
        let settleC18 = trackerC18.settledAt ?? -1
        check(abs(settleC18 - 8.99) < 0.3, String(format: "settles where the app did (%.2f s; app 8.99 s)", settleC18))
        check(abs(trackerC18.stepTimes.count - 41) <= 5, "step count near the app's 41 (\(trackerC18.stepTimes.count))")
        check(StereoGate.passes(events: testC18.events) == true, "test C run 18 passes the stereo gate throughout")

        print("Short run, build 57, test C run 19 (device, 5 Dec 2026; camera throughout)")
        let testC19 = try load(directory.appendingPathComponent("pocket-conversation-testC-run19-build57-2026-12-05.json"))
        let (trackerC19, _) = run(testC19)
        let settleC19 = trackerC19.settledAt ?? -1
        check(abs(settleC19 - 5.00) < 0.3, String(format: "settles where the app did (%.2f s; app 5.00 s)", settleC19))
        check(abs(trackerC19.stepTimes.count - 26) <= 5, "step count near the app's 26 (\(trackerC19.stepTimes.count))")
        check(StereoGate.passes(events: testC19.events) == true, "test C run 19 passes the stereo gate throughout")

        print("Demo rehearsal with relocation, build 59, test C run 20 (device, 5 Dec 2026; camera throughout)")
        let testC20 = try load(directory.appendingPathComponent("pocket-conversation-testC-run20-build59-2026-12-05.json"))
        let (trackerC20, _) = run(testC20)
        let settleC20 = trackerC20.settledAt ?? -1
        check(abs(settleC20 - 12.56) < 0.3, String(format: "settles where the app did (%.2f s; app 12.56 s)", settleC20))
        check(abs(trackerC20.stepTimes.count - 97) <= 5, "step count near the app's 97 (\(trackerC20.stepTimes.count))")
        check(StereoGate.passes(events: testC20.events) == true, "test C run 20 passes the stereo gate throughout")

        print("Short rehearsal, build 60, test C run 21 (device, 5 Dec 2026)")
        let testC21 = try load(directory.appendingPathComponent("pocket-conversation-testC-run21-build60-2026-12-05.json"))
        let (trackerC21, _) = run(testC21)
        let settleC21 = trackerC21.settledAt ?? -1
        check(abs(settleC21 - 14.89) < 0.3, String(format: "settles where the app did (%.2f s; app 14.89 s)", settleC21))
        check(abs(trackerC21.stepTimes.count - 3) <= 5, "step count near the app's 3 (\(trackerC21.stepTimes.count))")

        print("Demo rehearsal with two moves (missed), build 61, test C run 22 (device, 5 Dec 2026)")
        let testC22 = try load(directory.appendingPathComponent("pocket-conversation-testC-run22-build61-2026-12-05.json"))
        let (trackerC22, _) = run(testC22)
        let settleC22 = trackerC22.settledAt ?? -1
        check(abs(settleC22 - 13.77) < 0.3, String(format: "settles where the app did (%.2f s; app 13.77 s)", settleC22))
        check(abs(trackerC22.stepTimes.count - 51) <= 5, "step count near the app's 51 (\(trackerC22.stepTimes.count))")

        print("Full demo rehearsal with both moves, build 62, test C run 23 (device, 5 Dec 2026; camera 100%)")
        let testC23 = try load(directory.appendingPathComponent("pocket-conversation-testC-run23-build62-2026-12-05.json"))
        let (trackerC23, _) = run(testC23)
        let settleC23 = trackerC23.settledAt ?? -1
        check(abs(settleC23 - 14.93) < 0.3, String(format: "settles where the app did (%.2f s; app 14.93 s)", settleC23))
        check(abs(trackerC23.stepTimes.count - 83) <= 5, "step count near the app's 83 (\(trackerC23.stepTimes.count))")
        check(StereoGate.passes(events: testC23.events) == true, "test C run 23 passes the stereo gate throughout")

        print("Short rehearsal, build 63, test C run 24 (device, 5 Dec 2026; ended early)")
        let testC24 = try load(directory.appendingPathComponent("pocket-conversation-testC-run24-build63-2026-12-05.json"))
        let (trackerC24, _) = run(testC24)
        let settleC24 = trackerC24.settledAt ?? -1
        check(abs(settleC24 - 15.03) < 0.3, String(format: "settles where the app did (%.2f s; app 15.03 s)", settleC24))

        print("Demo rehearsal with both moves, build 64, test C run 25 (device, 5 Dec 2026; camera 100%)")
        let testC25 = try load(directory.appendingPathComponent("pocket-conversation-testC-run25-build64-2026-12-05.json"))
        let (trackerC25, _) = run(testC25)
        let settleC25 = trackerC25.settledAt ?? -1
        check(abs(settleC25 - 18.96) < 0.3, String(format: "settles where the app did (%.2f s; app 18.96 s)", settleC25))
        check(StereoGate.passes(events: testC25.events) == true, "test C run 25 passes the stereo gate throughout")

        print("Demo rehearsal, build 66, test C run 26 (device, 5 Dec 2026; camera 100%)")
        let testC26 = try load(directory.appendingPathComponent("pocket-conversation-testC-run26-build66-2026-12-05.json"))
        let (trackerC26, _) = run(testC26)
        let settleC26 = trackerC26.settledAt ?? -1
        check(abs(settleC26 - 15.71) < 0.3, String(format: "settles where the app did (%.2f s; app 15.71 s)", settleC26))
        check(StereoGate.passes(events: testC26.events) == true, "test C run 26 passes the stereo gate throughout")

        print("Full demo rehearsal, build 67, test C run 27 (device, 5 Dec 2026; camera 100%; ended by the goodbye)")
        let testC27 = try load(directory.appendingPathComponent("pocket-conversation-testC-run27-build67-2026-12-05.json"))
        let (trackerC27, _) = run(testC27)
        let settleC27 = trackerC27.settledAt ?? -1
        check(abs(settleC27 - 14.24) < 0.3, String(format: "settles where the app did (%.2f s; app 14.24 s)", settleC27))
        check(StereoGate.passes(events: testC27.events) == true, "test C run 27 passes the stereo gate throughout")

        print("First take with the capture build, build 70, test C run 28 (device, 5 Dec 2026; camera 99%; ended by the goodbye)")
        let testC28 = try load(directory.appendingPathComponent("pocket-conversation-testC-run28-build70-2026-12-05.json"))
        let (trackerC28, _) = run(testC28)
        let settleC28 = trackerC28.settledAt ?? -1
        check(abs(settleC28 - 2.12) < 0.3, String(format: "settles where the app did (%.2f s; app 2.12 s)", settleC28))
        check(StereoGate.passes(events: testC28.events) == true, "test C run 28 passes the stereo gate throughout")

        print("Near-perfect take, build 72, test C run 29 (device, 5 Dec 2026; quiet start; ended by the goodbye)")
        let testC29 = try load(directory.appendingPathComponent("pocket-conversation-testC-run29-build72-2026-12-05.json"))
        let (trackerC29, _) = run(testC29)
        let settleC29 = trackerC29.settledAt ?? -1
        check(abs(settleC29 - 15.42) < 0.3, String(format: "settles where the app did (%.2f s; app 15.42 s)", settleC29))
        check(StereoGate.passes(events: testC29.events) == true, "test C run 29 passes the stereo gate throughout")

        print("Demo v4 rehearsal, build 76, test C run 30 (device, 7 Dec 2026; participant view; ended by the goodbye)")
        let testC30 = try load(directory.appendingPathComponent("pocket-conversation-testC-run30-build76-2026-12-07.json"))
        let (trackerC30, _) = run(testC30)
        let settleC30 = trackerC30.settledAt ?? -1
        check(abs(settleC30 - 7.42) < 0.3, String(format: "settles where the app did (%.2f s; app 7.42 s)", settleC30))
        check(StereoGate.passes(events: testC30.events) == true, "test C run 30 passes the stereo gate throughout")

        print("Demo v6 rehearsal, build 82, test C run 31 (device, 7 Dec 2026; built-in voice; ended by the goodbye)")
        let testC31 = try load(directory.appendingPathComponent("pocket-conversation-testC-run31-build82-2026-12-07.json"))
        let (trackerC31, _) = run(testC31)
        let settleC31 = trackerC31.settledAt ?? -1
        check(abs(settleC31 - 26.7) < 0.3, String(format: "settles where the app did (%.2f s; app 26.7 s)", settleC31))
        check(StereoGate.passes(events: testC31.events) == true, "test C run 31 passes the stereo gate throughout")

        print("Demo v7 rehearsal, build 84, test C run 32 (device, 7 Dec 2026; built-in voices; stopped at beat 10)")
        let testC32 = try load(directory.appendingPathComponent("pocket-conversation-testC-run32-build84-2026-12-07.json"))
        let (trackerC32, _) = run(testC32)
        let settleC32 = trackerC32.settledAt ?? -1
        check(abs(settleC32 - 26.91) < 0.3, String(format: "settles where the app did (%.2f s; app 26.91 s)", settleC32))
        check(StereoGate.passes(events: testC32.events) == true, "test C run 32 passes the stereo gate throughout")

        print("Demo v7 final take, build 86, test C run 33 (device, 7 Dec 2026; ElevenLabs; ended by the goodbye)")
        let testC33 = try load(directory.appendingPathComponent("pocket-conversation-testC-run33-build86-2026-12-07.json"))
        let (trackerC33, _) = run(testC33)
        let settleC33 = trackerC33.settledAt ?? -1
        check(abs(settleC33 - 7.16) < 0.3, String(format: "settles where the app did (%.2f s; app 7.16 s)", settleC33))
        check(StereoGate.passes(events: testC33.events) == true, "test C run 33 passes the stereo gate throughout")

        if failures.isEmpty { print("Passed: replay of archived device exports.") }
        else { print("\(failures.count) replay check(s) failed."); exit(1) }
    }
}
