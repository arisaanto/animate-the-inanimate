import Foundation

struct StreamMetrics: Codable {
    private(set) var count = 0
    private(set) var firstSample: Double?
    private(set) var lastSample: Double?
    private(set) var firstDelivery: Double?
    private(set) var lastDelivery: Double?
    private(set) var largestSampleGap = 0.0
    private(set) var largestDeliveryGap = 0.0
    private(set) var nonIncreasingSamples = 0

    mutating func add(sample: Double, delivery: Double) {
        guard sample.isFinite, delivery.isFinite else { return }
        if let previous = lastSample {
            if sample <= previous { nonIncreasingSamples += 1 }
            largestSampleGap = max(largestSampleGap, sample - previous)
        }
        if let previous = lastDelivery { largestDeliveryGap = max(largestDeliveryGap, delivery - previous) }
        if firstSample == nil { firstSample = sample; firstDelivery = delivery }
        lastSample = sample
        lastDelivery = delivery
        count += 1
    }

    var observedHz: Double? {
        guard count > 1, nonIncreasingSamples == 0,
              let firstSample, let lastSample, lastSample > firstSample else { return nil }
        return Double(count - 1) / (lastSample - firstSample)
    }

    // Include missing start/end coverage: a stream that stops halfway must not look continuous.
    func largestUncoveredInterval(start: Double, end: Double) -> Double {
        guard let firstDelivery, let lastDelivery else { return max(0, end - start) }
        return max(largestDeliveryGap, max(0, firstDelivery - start), max(0, end - lastDelivery))
    }
}

struct MotionRecord: Codable {
    let stream: String
    let sampleTime: Double
    let deliveredUptime: Double
    let userAccelerationG: [Double]
    let gravityG: [Double]
    let rotationRateRadiansPerSecond: [Double]
    let quaternionXYZW: [Double]
    let rotationMatrixRowMajor: [Double]
}

struct ProbeEvent: Codable {
    let uptime: Double
    let name: String
}

struct ProbeReport: Codable {
    let schemaVersion: Int
    let device: String
    let osVersion: String
    let mode: String
    let pocket: String
    let startedAt: Date
    let startUptime: Double
    let endUptime: Double
    let outcome: String
    let phone: StreamMetrics
    let headphones: StreamMetrics
    let microphoneBuffers: Int
    let microphonePeakDBFS: Float?
    let events: [ProbeEvent]
    let records: [MotionRecord]
    let interpretation: String
}
