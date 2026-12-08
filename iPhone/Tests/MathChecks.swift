import Foundation
import simd

@main
enum MathChecks {
    static func main() {
        func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }
        func near(_ actual: Float, _ expected: Float, tolerance: Float = 0.0001) -> Bool { abs(actual - expected) < tolerance }
        let front = SpatialMath.forward(heading: 0, pitch: 0)
        check(simd_distance(front, SIMD3<Float>(0, 0, -1)) < 0.0001, "Default audio forward must be negative Z")
        let leftTurn = SpatialMath.headphoneHeading(referenceWorld: 0, referenceYaw: 0, currentYaw: .pi / 2, reversed: false)
        check(near(leftTurn, -.pi / 2), "Positive headphone yaw must map to a left world turn")
        let right = SpatialMath.forward(heading: .pi / 2, pitch: 0)
        check(simd_distance(right, SIMD3<Float>(1, 0, 0)) < 0.0001, "Right turn must face positive X")
        let seam = SpatialMath.headphoneHeading(referenceWorld: 0, referenceYaw: 179 * .pi / 180, currentYaw: -179 * .pi / 180, reversed: false)
        check(near(seam, -2 * .pi / 180), "Yaw calibration must cross the ±180-degree seam without a full turn")
        let tilted = SpatialMath.forward(heading: 0.4, pitch: -0.5)
        let up = SpatialMath.up(orthogonalTo: tilted, opticalUp: SIMD3(0.2, 1, 0.1))
        check(abs(simd_dot(tilted, up)) < 0.0001 && near(simd_length(up), 1), "Listener forward/up must be orthonormal")
        var face = matrix_identity_float4x4
        face.columns.3 = SIMD4(4, 1.2, -2, 1)
        check(simd_distance(SpatialMath.position(face), SIMD3(4, 1.2, -2)) < 0.0001, "Head position must come from face translation, not camera position")
        let intrinsics = simd_float3x3(columns: (SIMD3(100, 0, 0), SIMD3(0, 100, 0), SIMD3(50, 50, 1)))
        let point = SpatialMath.worldPoint(imagePixel: SIMD2(60, 70), depth: 2, intrinsics: intrinsics, cameraTransform: face)
        check(simd_distance(point, SIMD3(4.2, 0.8, -4)) < 0.0001, "Depth must project forward, with image down mapping to camera down")
        check(near(SpatialMath.compensationDB(distance: 1, enabled: true), 0), "Reference distance gain")
        check(near(SpatialMath.compensationDB(distance: 2, enabled: true), 2), "One doubling compensation")
        check(near(SpatialMath.compensationDB(distance: 8, enabled: true), 6), "Compensation at three doublings")
        check(near(SpatialMath.compensationDB(distance: 32, enabled: true), 6), "Compensation must be capped")
        check(near(SpatialMath.compensationDB(distance: 8, enabled: false), 0), "Compensation off")
        // In ideal direct-path propagation, bounded compensation must still leave a distance change.
        let receivedAtTwo = SpatialMath.compensationDB(distance: 2, enabled: true) - 20 * log10(Float(2))
        check(receivedAtTwo < -3.9 && receivedAtTwo > -4.1, "Compensation must not accidentally erase propagation")
        // Build 28: the start figurine is the one you face. Test C run 2 hand-over (device): head heading 8.4°, Alexander
        // 0.95 m ahead, the Guitarist 4.5 m behind; the app started with the Guitarist because it was selected.
        let listenerC2 = SIMD3<Float>(-0.73, 0.42, 0.27)
        let figurinesC2: [(id: String, position: SIMD3<Float>)] = [("alexander", SIMD3(-0.65, -0.52, -0.68)), ("guitarist", SIMD3(-3.38, -0.56, 3.83))]
        check(SpatialMath.facedObject(figurinesC2, listener: listenerC2, heading: 8.43 * .pi / 180) == "alexander", "Facing Alexander at hand-over starts with Alexander")
        check(SpatialMath.facedObject(figurinesC2, listener: listenerC2, heading: -143 * .pi / 180) == "guitarist", "Facing the Guitarist starts with the Guitarist")
        check(SpatialMath.facedObject(figurinesC2, listener: listenerC2, heading: 80 * .pi / 180) == nil, "Facing neither falls back to the selection")
        print("Passed: start figurine by facing, coordinate conventions, depth projection, yaw wrap, optical head position, orthogonal listener vectors, bounded compensation.")
    }
}
