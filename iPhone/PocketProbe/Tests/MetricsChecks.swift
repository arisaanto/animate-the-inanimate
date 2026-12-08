import Foundation

@main
struct MetricsChecks {
    static func main() {
        var metrics = StreamMetrics()
        precondition(metrics.observedHz == nil)
        precondition(metrics.largestUncoveredInterval(start: 0, end: 60) == 60)
        for index in 0...50 { metrics.add(sample: Double(index) / 50, delivery: 10 + Double(index) / 50) }
        precondition(abs(metrics.observedHz! - 50) < 0.001)
        precondition(abs(metrics.largestUncoveredInterval(start: 10, end: 11) - 0.02) < 0.001)
        // A stopped stream must expose its 49-second missing tail, not just 20ms sample intervals.
        precondition(metrics.largestUncoveredInterval(start: 10, end: 60) == 49)
        metrics.add(sample: 1, delivery: 14)
        precondition(metrics.nonIncreasingSamples == 1)
        precondition(metrics.observedHz == nil)
        precondition(metrics.largestDeliveryGap == 3)
        metrics.add(sample: .nan, delivery: 15)
        precondition(metrics.count == 52)
        let data = try! JSONEncoder().encode(metrics)
        let decoded = try! JSONDecoder().decode(StreamMetrics.self, from: data)
        precondition(decoded.count == metrics.count && decoded.nonIncreasingSamples == 1)
        print("Passed: sample rates, missing stream/tail coverage, delivery stalls, duplicate timestamps, invalid values and JSON round trip.")
    }
}
