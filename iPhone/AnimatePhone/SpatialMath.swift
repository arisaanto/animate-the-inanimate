import Foundation
import simd

enum SpatialMath {
    static func wrap(_ radians: Float) -> Float { atan2(sin(radians), cos(radians)) }

    static func position(_ transform: simd_float4x4) -> SIMD3<Float> {
        SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
    }

    static func worldPoint(imagePixel: SIMD2<Float>, depth: Float, intrinsics: simd_float3x3,
                           cameraTransform: simd_float4x4) -> SIMD3<Float> {
        let ray = intrinsics.inverse * SIMD3(imagePixel.x, imagePixel.y, 1)
        // Camera image axes point right/down/forward. ARKit camera axes point right/up/back.
        let world = cameraTransform * SIMD4(ray.x * depth, -ray.y * depth, -depth, 1)
        return SIMD3(world.x, world.y, world.z)
    }

    // ARFaceAnchor's positive Z points out of the face; +Y points toward the top of the head.
    static func faceForward(_ transform: simd_float4x4) -> SIMD3<Float> {
        simd_normalize(SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z))
    }

    static func faceUp(_ transform: simd_float4x4) -> SIMD3<Float> {
        simd_normalize(SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z))
    }

    static func heading(_ forward: SIMD3<Float>) -> Float { atan2(forward.x, -forward.z) }

    static func forward(heading: Float, pitch: Float) -> SIMD3<Float> {
        SIMD3(sin(heading) * cos(pitch), sin(pitch), -cos(heading) * cos(pitch))
    }

    static func up(orthogonalTo forward: SIMD3<Float>, opticalUp: SIMD3<Float>) -> SIMD3<Float> {
        let projected = opticalUp - simd_dot(opticalUp, forward) * forward
        if simd_length(projected) > 0.1 { return simd_normalize(projected) }
        let right = SIMD3<Float>(cos(heading(forward)), 0, sin(heading(forward)))
        return simd_normalize(simd_cross(right, forward))
    }

    /// The figurine most nearly in front of the head (heading in radians, bearing convention atan2(x, -z)); ties are
    /// broken towards the nearer one (1 m counts as about 6°). Nil when nothing is within 60° of the nose.
    static func facedObject(_ objects: [(id: String, position: SIMD3<Float>)], listener: SIMD3<Float>, heading: Float) -> String? {
        let scored = objects.compactMap { o -> (String, Float)? in
            let dx = o.position.x - listener.x, dz = o.position.z - listener.z
            let distance = (dx * dx + dz * dz).squareRoot()
            guard distance > 0.05 else { return (o.id, 0) }
            let angle = abs(SpatialMath.wrap(atan2(dx, -dz) - heading))
            guard angle < .pi / 3 else { return nil }
            return (o.id, angle + 0.1 * distance)
        }
        return scored.min { $0.1 < $1.1 }?.0
    }

    static func headphoneHeading(referenceWorld: Float, referenceYaw: Float, currentYaw: Float, reversed: Bool) -> Float {
        // Same horizontal convention as the Mac proof: positive Core Motion yaw is left.
        let delta = wrap(currentYaw - referenceYaw)
        return wrap(referenceWorld + (reversed ? delta : -delta))
    }

    // Vocal effort: talkers raise their level by roughly 1.3–2.2 dB per doubling of distance (Pelegrín-García et al.,
    // JASA 2011, from the abstract). A bounded design parameter, not a fitted model.
    static func compensationDB(distance: Float, enabled: Bool) -> Float {
        guard enabled, distance.isFinite, distance > 1 else { return 0 }
        return min(6, 2 * log2(distance))
    }
}
