import ARKit
import RoomPlan
import AVFoundation
import CoreMotion
import SceneKit
import SwiftUI
import simd

@MainActor
final class ExperienceModel: NSObject, ObservableObject, @preconcurrency ARSessionDelegate, @preconcurrency CMHeadphoneMotionManagerDelegate {
    @Published var status = "Start tracking to place a voice."
    @Published var worldStatus = "Camera not started"
    @Published var surfaceStatus = "Start tracking to enable placement."
    @Published var canPlaceObject = false
    @Published var headStatus = "Head position not measured"
    @Published var motionStatus = "AirPods motion not started"
    @Published var distanceText = "—"
    @Published var isStarted = false
    @Published var isPlaying = false
    @Published var hasSource = false
    @Published var calibrated = false
    /// Which figurine the camera setup is placing (build 17). Each keeps its own voice point.
    @Published var selectedObjectID = ObjectProfile.alexander.id { didSet { if oldValue != selectedObjectID { selectObject() } } }
    @Published private(set) var placedObjectIDs: Set<String> = []
    var objectName: String { ObjectProfile.profile(selectedObjectID).name }
    static let supportsDepthPlacement = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    @Published var useDepthPlacement = ExperienceModel.supportsDepthPlacement
    @Published var voiceHeight: Double = ObjectProfile.alexander.defaultHeight
    @Published var anchored = true
    @Published var roomCues = true
    @Published var compensate = true
    @Published var reverseYaw = false
    /// App output level before the system volume (build 27: 1.0; 0.65 made voices too quiet in test C run 1).
    @Published var volume: Double = 1.0
    @Published var outputName = "—"
    @Published var diagnostics = ""
    @Published var isCalibrating = false
    @Published private(set) var pocketActive = false
    /// Build 19: a room saved after placement, restored on the next start so nothing has to be placed again.
    @Published private(set) var roomStatus = ExperienceModel.hasSavedRoom ? "A saved room is on this phone." : "No saved room yet."
    @Published private(set) var restoringRoom = false
    /// Receives every AirPods motion sample (record, Core Motion yaw) while a pocket conversation runs.
    var headphoneSink: ((MotionRecord, Float) -> Void)?
    /// Build 44: camera position for the conversation while the phone is worn in a breast pocket, camera out:
    /// (camera position, camera viewing direction, tracking state text, tracking normal).
    var cameraSink: ((SIMD3<Float>, SIMD3<Float>, String, Bool) -> Void)?
    /// Build 44: whether this pocket conversation keeps world tracking running (option "Track position with the camera").
    private(set) var cameraInPocket = false
    let conversation = LocalConversation()

    private weak var view: ARSCNView?
    private let motion = CMHeadphoneMotionManager()
    private var audio: PhoneAudio?
    private let speechRenderer = SpeechBufferRenderer()
    private var conversationTask: Task<Void, Never>?
    private var interactionID = UUID()
    private var lastReplyBuffer: AVAudioPCMBuffer?
    private var lastReplyVoiceID: String?
    private var sourceNode: SCNNode { nodes[selectedObjectID] ?? SCNNode() }
    private var nodes: [String: SCNNode] = [:]
    private var anchors: [String: ARAnchor] = [:]
    /// Build 69: room scan (RoomPlan) on this same AR session, so walls, furniture, figurines and the walk share one frame.
    @Published private(set) var isScanningRoom = false
    @Published private(set) var roomScanStatus = ExperienceModel.hasRoomScan ? "A room scan is on this phone." : "No room scan yet."
    private var roomCapture: RoomCaptureSession?
    private var scannedRooms: [CapturedRoom] = []
    private var scanStartedAt: Date?
    /// Build 70: Finish scan is only offered after a few seconds (build 69: a scan ended after 3 s, possibly a double tap).
    @Published private(set) var canFinishScan = false
    private var finishRequested = false
    private var scanLog: [String] = []
    private var heights: [String: Double] = [:]
    private var sourceAnchor: ARAnchor?
    private var surfacePoint: SIMD3<Float>?
    private var sourcePoint: SIMD3<Float>?
    private var faceTransform: simd_float4x4?
    private var listenerPoint: SIMD3<Float>?
    private var currentYaw: Float?
    private var referenceYaw: Float?
    private var referenceHeading: Float?
    private var lastFace = -Double.infinity
    private var lastMotion = -Double.infinity
    private var lastFrame = -Double.infinity
    private var previousFrameTime = 0.0
    private var lastSurfaceCheck = -Double.infinity
    private var worldNormal = false
    private var watchdog: Timer?
    private var calibrationTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var savingRoom = false

    private static var roomURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("room.arworldmap")
    }
    static var hasSavedRoom: Bool { FileManager.default.fileExists(atPath: roomURL.path) }
    private static let anchorPrefix = "Object voice: "

    override init() {
        super.init()
        motion.delegate = self
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                guard let self else { return }
                self.refreshRoute()
                guard self.isStarted || self.isPlaying || self.conversation.phase != .idle else { return }
                // Our own input/output category changes are part of a conversation turn.
                if rawReason == AVAudioSession.RouteChangeReason.categoryChange.rawValue { return }
                if [.authorizing, .listening, .finishing].contains(self.conversation.phase),
                   rawReason != AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
                   rawReason != AVAudioSession.RouteChangeReason.noSuitableRouteForCategory.rawValue { return }
                self.pauseAudio("Audio output changed. Check the AirPods route and press Listen again.")
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isStarted || self.isPlaying || self.conversation.phase != .idle else { return }
                self.pauseAudio("Audio was interrupted. Press Listen when ready.")
            }
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver); watchdog?.invalidate(); calibrationTimer?.invalidate() }

    func attach(_ view: ARSCNView) {
        self.view = view
        view.session.delegate = self
        view.session.delegateQueue = .main
        view.automaticallyUpdatesLighting = false
        view.scene = SCNScene()
        for profile in ObjectProfile.all {
            let sphere = SCNSphere(radius: 0.012)
            sphere.firstMaterial?.lightingModel = .constant
            sphere.firstMaterial?.diffuse.contents = profile.id == ObjectProfile.alexander.id ? UIColor.systemOrange : UIColor.systemTeal
            let node = SCNNode(geometry: sphere)
            node.isHidden = true
            view.scene.rootNode.addChildNode(node)
            nodes[profile.id] = node
        }
        refreshRoute()
    }

    func start() {
        guard ARWorldTrackingConfiguration.isSupported,
              ARWorldTrackingConfiguration.supportsUserFaceTracking else {
            status = "This device does not support the combined rear-world/front-face tracking used by this prototype."
            return
        }
        guard !isStarted else { return }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                if granted { self.runSession() }
                else { self.status = "Camera permission is needed to register the object and measure head position. Enable it in Settings to continue." }
            }
        }
    }

    static func trackingConfiguration() -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = [.horizontal]
        configuration.userFaceTrackingEnabled = true
        configuration.isLightEstimationEnabled = false
        if Self.supportsDepthPlacement { configuration.frameSemantics.insert(.sceneDepth) }
        return configuration
    }

    private func runSession() {
        guard let view else { status = "Camera view is not ready."; return }
        let configuration = Self.trackingConfiguration()
        restoringRoom = false
        if let data = try? Data(contentsOf: Self.roomURL),
           let map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) {
            configuration.initialWorldMap = map
            restoringRoom = true
            roomStatus = "Recognising your room. Move the phone slowly so it sees the figurines and their surroundings."
        }
        sourceAnchor = nil; sourcePoint = nil; surfacePoint = nil
        faceTransform = nil; listenerPoint = nil
        referenceYaw = nil; referenceHeading = nil
        calibrated = false; hasSource = false; nodes.values.forEach { $0.isHidden = true }
        anchors = [:]; placedObjectIDs = []
        worldNormal = false; lastFace = -.infinity; lastMotion = -.infinity; lastFrame = -.infinity
        lastSurfaceCheck = -.infinity
        canPlaceObject = false
        surfaceStatus = "Getting camera position."
        view.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        motion.startConnectionStatusUpdates()
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, error in
            let yaw = sample.map { Float($0.attitude.yaw) }
            let record = sample.map { MotionRecord.from($0, stream: "headphones") }
            let errorText = error?.localizedDescription
            Task { @MainActor in
                guard let self else { return }
                if let errorText {
                    self.motionStatus = "Motion: \(errorText)"
                    self.pauseAudio("AirPods motion is unavailable.")
                    return
                }
                guard let yaw else { return }
                if let record { self.headphoneSink?(record, yaw) }
                self.currentYaw = yaw
                self.lastMotion = self.now
                self.motionStatus = "AirPods yaw live"
            }
        }
        isStarted = true
        UIApplication.shared.isIdleTimerDisabled = true
        status = restoringRoom ? "Looking for your saved room…" : "Tap \(objectName)'s head on the screen to place its voice."
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkFreshness() }
        }
    }

    /// What the pocket conversation needs from the camera session: the voice point, the last camera-measured
    /// head position, and the AirPods yaw ↔ world heading calibration. Pitch and roll are not carried over:
    /// once pocketed, the head is assumed level.
    func pocketHandover(voices: [String: String], record: Bool, renderMode: RenderMode, materialVoices: Bool, listenerName: String) -> PocketHandover? {
        guard calibrated, let source = sourcePoint, let listener = listenerPoint,
              let baseYaw = referenceYaw, let baseHeading = referenceHeading, let yaw = currentYaw,
              now - lastFace < 0.5, now - lastMotion < 0.75 else { return nil }
        var objects: [PocketObject] = []
        for profile in ObjectProfile.all {
            guard let anchor = anchors[profile.id] else { continue }
            let position = profile.id == selectedObjectID ? source
                : (view?.session.currentFrame?.anchors.first { $0.identifier == anchor.identifier }).map { SpatialMath.position($0.transform) }
                  ?? SpatialMath.position(anchor.transform)
            objects.append(PocketObject(profile: profile, position: position, voiceID: voices[profile.id] ?? conversation.selectedVoice))
        }
        // Build 28: the conversation starts with the figurine you are facing, not the one chosen in the picker (test C
        // run 2 started with the Guitarist 148° behind the listener because it was selected).
        let heading = SpatialMath.headphoneHeading(referenceWorld: baseHeading, referenceYaw: baseYaw, currentYaw: yaw, reversed: reverseYaw)
        // Build 66: no figurine needs to be selected to start: the one you face, else the nearest.
        let nearest = objects.min(by: { simd_distance($0.position, listener) < simd_distance($1.position, listener) })?.profile.id
        let start = SpatialMath.facedObject(objects.map { ($0.profile.id, $0.position) }, listener: listener, heading: heading) ?? nearest ?? selectedObjectID
        return PocketHandover(source: source, listener: listener, referenceYaw: baseYaw, referenceHeading: baseHeading,
                              yawAtHandover: yaw, reverseYaw: reverseYaw, objectName: objectName,
                              voiceID: voices[selectedObjectID] ?? conversation.selectedVoice, volume: Float(volume),
                              objects: objects, startObjectID: start, record: record, renderMode: renderMode, materialVoices: materialVoices,
                              listenerName: String(listenerName.prefix(40)))
    }

    /// Stops the cameras but keeps the AirPods motion stream (and its yaw reference) running.
    /// Build 44: with `keepCamera`, world tracking keeps running (rear camera only, same world, no reset), so the
    /// conversation gets the listener position from the camera in a breast pocket instead of step counting.
    func beginPocketMode(keepCamera: Bool = false) {
        pauseAudio(nil)
        audio?.suspend()
        cameraInPocket = keepCamera
        if keepCamera {
            // Build 48: the calibration session keeps running untouched. Builds 44–47 ran a new configuration here; the
            // session re-initialised ("initializing" at hand-over in runs 10–12) and in run 12 the camera path came out
            // rotated about 55–73° against the room the figurines were placed in (the saved-room alignment was lost).
        } else {
            view?.session.pause()
        }
        watchdog?.invalidate(); watchdog = nil
        calibrationTimer?.invalidate(); calibrationTimer = nil; isCalibrating = false
        pocketActive = true
        status = "Pocket conversation running. The cameras are off."
    }

    func endPocketMode() {
        headphoneSink = nil
        cameraSink = nil
        cameraInPocket = false
        pocketActive = false
        stopSession()
    }

    func stopSession() {
        guard !pocketActive else { return }
        pauseAudio(nil)
        audio?.suspend()
        view?.session.pause()
        motion.stopDeviceMotionUpdates(); motion.stopConnectionStatusUpdates()
        watchdog?.invalidate(); watchdog = nil
        calibrationTimer?.invalidate(); calibrationTimer = nil; isCalibrating = false
        isStarted = false; calibrated = false
        canPlaceObject = false
        surfaceStatus = "Tracking stopped."
        referenceYaw = nil; referenceHeading = nil
        UIApplication.shared.isIdleTimerDisabled = false
        status = "Tracking stopped. Starting again will require replacing the source and recalibrating."
    }

    func placeObject() {
        guard isStarted, worldNormal, now - lastFrame <= 0.4, let view,
              let frame = view.session.currentFrame else {
            status = "Start tracking and wait for a stable camera view first."
            return
        }
        if useDepthPlacement {
            guard let point = depthPoint(frame) else {
                status = "No reliable depth at the crosshair. Try another angle or switch to Surface + height."
                canPlaceObject = false
                return
            }
            surfacePoint = nil
            setSourcePoint(point, in: view)
            status = "Check the orange dot against the object, then calibrate."
            return
        }
        let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        guard let query = view.raycastQuery(from: centre, allowing: .existingPlaneGeometry, alignment: .horizontal),
              let result = view.session.raycast(query).first else {
            status = "No mapped horizontal surface at the crosshair. Scan the table/cabinet top, then aim at the surface beneath the figurine."
            canPlaceObject = false
            return
        }
        surfacePoint = SpatialMath.position(result.worldTransform)
        updateSourceHeight()
        status = "Set the voice height for this object, check the orange dot, then calibrate."
    }

    /// Switches the setup to another figurine: its own voice point (if placed) and its own height.
    private func selectObject() {
        sourceAnchor = anchors[selectedObjectID]
        sourcePoint = sourceAnchor.map { SpatialMath.position($0.transform) }
        if let frame = view?.session.currentFrame,
           let updated = frame.anchors.first(where: { $0.identifier == sourceAnchor?.identifier }) {
            sourcePoint = SpatialMath.position(updated.transform)
        }
        voiceHeight = heights[selectedObjectID] ?? ObjectProfile.profile(selectedObjectID).defaultHeight
        surfacePoint = sourcePoint.map { $0 - SIMD3<Float>(0, Float(voiceHeight), 0) }
        hasSource = sourcePoint != nil
        pauseAudio(nil)
        resetConversation()
        status = hasSource ? "\(objectName) is placed. Calibrate facing whichever figurine you will start with."
                           : "Aim at the surface under \(objectName), then tap Place voice."
    }

    func refreshPlacement() {
        canPlaceObject = false
        guard isStarted, now - lastFrame <= 0.4, let frame = view?.session.currentFrame else { return }
        updateSurfaceStatus(frame)
    }

    private func depthPoint(_ frame: ARFrame, normalized: CGPoint? = nil) -> SIMD3<Float>? {
        guard let depthData = frame.sceneDepth, let confidence = depthData.confidenceMap else { return nil }
        let depthMap = depthData.depthMap
        let width = CVPixelBufferGetWidth(depthMap), height = CVPixelBufferGetHeight(depthMap)
        guard width > 0, height > 0,
              CVPixelBufferGetWidth(confidence) == width, CVPixelBufferGetHeight(confidence) == height,
              CVPixelBufferGetPixelFormatType(depthMap) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferGetPixelFormatType(confidence) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(depthMap, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard CVPixelBufferLockBaseAddress(confidence, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) }
        guard let depthBytes = CVPixelBufferGetBaseAddress(depthMap),
              let confidenceBytes = CVPixelBufferGetBaseAddress(confidence) else { return nil }

        // Crosshair mode: the centre pixel at high confidence. Tap mode (build 26): the nearest surface around the tap
        // (15th percentile of medium-or-better depths within 3 depth pixels), so a small figurine wins over the table,
        // wall or objects behind it. LiDAR depth is 256×192, so a 10 cm figurine covers only a few pixels; build 19's
        // median often landed behind it (Aris, 4 Dec 2026). The voice only needs to come from the figurine's vicinity.
        let x: Int, y: Int, depth: Float
        if let normalized {
            x = min(width - 1, max(0, Int(normalized.x * CGFloat(width))))
            y = min(height - 1, max(0, Int(normalized.y * CGFloat(height))))
            var values: [Float] = []
            for dy in -3...3 { for dx in -3...3 {
                let px = x + dx, py = y + dy
                guard px >= 0, py >= 0, px < width, py < height else { continue }
                let q = confidenceBytes.load(fromByteOffset: py * CVPixelBufferGetBytesPerRow(confidence) + px, as: UInt8.self)
                guard q >= UInt8(ARConfidenceLevel.medium.rawValue) else { continue }
                let d = depthBytes.load(fromByteOffset: py * CVPixelBufferGetBytesPerRow(depthMap) + px * MemoryLayout<Float>.stride, as: Float.self)
                if d.isFinite, d > 0 { values.append(d) }
            } }
            guard values.count >= 5 else { return nil }
            depth = values.sorted()[values.count * 15 / 100]
        } else {
            x = width / 2; y = height / 2
            let quality = confidenceBytes.load(fromByteOffset: y * CVPixelBufferGetBytesPerRow(confidence) + x, as: UInt8.self)
            guard quality == UInt8(ARConfidenceLevel.high.rawValue) else { return nil }
            depth = depthBytes.load(fromByteOffset: y * CVPixelBufferGetBytesPerRow(depthMap) + x * MemoryLayout<Float>.stride, as: Float.self)
        }
        guard depth.isFinite, depth > 0 else { return nil }
        let imageSize = frame.camera.imageResolution
        let pixel = SIMD2((Float(x) + 0.5) * Float(imageSize.width) / Float(width),
                          (Float(y) + 0.5) * Float(imageSize.height) / Float(height))
        let point = SpatialMath.worldPoint(imagePixel: pixel, depth: depth, intrinsics: frame.camera.intrinsics,
                                           cameraTransform: frame.camera.transform)
        return point.x.isFinite && point.y.isFinite && point.z.isFinite ? point : nil
    }

    private func updateSurfaceStatus(_ frame: ARFrame) {
        guard worldNormal, let view else {
            canPlaceObject = false
            surfaceStatus = "Getting camera position. Keep the object and some surroundings in view."
            return
        }
        if useDepthPlacement {
            let point = depthPoint(frame)
            canPlaceObject = point != nil
            surfaceStatus = point != nil
                ? "Depth ready. Aim at the spot you want the voice to come from."
                : "Waiting for a clear depth reading. Try another angle or switch to Surface + height."
            return
        }
        let planeCount = frame.anchors.compactMap { $0 as? ARPlaneAnchor }
            .filter { $0.alignment == .horizontal }.count
        let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let query = view.raycastQuery(from: centre, allowing: .existingPlaneGeometry, alignment: .horizontal)
        let hit = query.flatMap { view.session.raycast($0).first }
        canPlaceObject = hit != nil
        if let hit {
            let distance = simd_distance(SpatialMath.position(frame.camera.transform),
                                         SpatialMath.position(hit.worldTransform))
            surfaceStatus = String(format: "Surface under crosshair · %.2f m from phone. Check that it is the tabletop, then tap Place voice.", distance)
        } else if planeCount > 0 {
            surfaceStatus = "\(planeCount) horizontal surface(s) mapped. Aim the crosshair at a clear patch of tabletop near the figurine’s base."
        } else {
            surfaceStatus = "Finding the table. Slowly move the phone sideways with the tabletop and its edge in view."
        }
    }

    // MARK: Build 19: tap placement and the saved room

    /// Places the selected figurine's voice where you tap it on screen: the LiDAR depth under your finger gives the
    /// 3-D point on the figurine itself, so there is no crosshair to line up and no height to type.
    func placeAtTap(_ point: CGPoint) {
        guard isStarted, worldNormal, let view, let frame = view.session.currentFrame else {
            status = restoringRoom ? "Still recognising the room. Keep moving the phone slowly." : "Wait for the camera to settle, then tap again."
            return
        }
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let orientation = view.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
        let toImage = frame.displayTransform(for: orientation, viewportSize: size).inverted()
        let normalized = CGPoint(x: point.x / size.width, y: point.y / size.height).applying(toImage)
        var placed: SIMD3<Float>?
        var how = "depth"
        if Self.supportsDepthPlacement { placed = depthPoint(frame, normalized: normalized) }
        if placed == nil,
           let query = view.raycastQuery(from: point, allowing: .estimatedPlane, alignment: .any),
           let hit = view.session.raycast(query).first {
            placed = SpatialMath.position(hit.worldTransform)
            // A tap that lands on the table top instead of the figurine: lift the voice to the figurine's usual height.
            if hit.worldTransform.columns.1.y > 0.8 { placed! += SIMD3(0, Float(ObjectProfile.profile(selectedObjectID).defaultHeight), 0) }
            how = "surface"
        }
        guard let point3 = placed else { status = "Couldn't measure that spot. Move a little closer and tap the figurine again."; return }
        surfacePoint = nil
        setSourcePoint(point3, in: view)
        clearRelocation(selectedObjectID)
        let distance = simd_distance(SpatialMath.position(frame.camera.transform), point3)
        let next = ObjectProfile.all.first { !placedObjectIDs.contains($0.id) }
        status = String(format: "%@ placed (%@, %.1f m away).", objectName, how, distance)
            + (next.map { " Now tap \($0.name). (Wrong spot? Choose \(objectName) above and tap again.)" }
               ?? " All set: tap Start conversation.")
        saveRoom()
        let message = status
        if let next { selectedObjectID = next.id }
        status = message
    }

    /// Saves the room and the placed figurines so the next start only has to recognise the room.
    func saveRoom() {
        guard let session = view?.session, !savingRoom, !anchors.isEmpty else { return }
        savingRoom = true
        session.getCurrentWorldMap { [weak self] map, error in
            let data = map.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
            Task { @MainActor in
                guard let self else { return }
                self.savingRoom = false
                if let data, (try? data.write(to: Self.roomURL, options: .atomic)) != nil {
                    self.roomStatus = "Room saved with \(self.placedObjectIDs.count) figurine(s). Next time it will recognise the room."
                } else {
                    self.roomStatus = "Room not saved yet (\(error.map { ($0 as NSError).code.description } ?? "map incomplete")). Look around a bit more."
                }
            }
        }
    }

    func forgetRoom() {
        try? FileManager.default.removeItem(at: Self.roomURL)
        UserDefaults.standard.removeObject(forKey: "relocations")
        roomStatus = "Saved room forgotten. Place the figurines again."
        if isStarted { stopSession(); start() }
    }

    private func restoreSavedAnchors(_ frame: ARFrame) {
        let saved = frame.anchors.filter { $0.name?.hasPrefix(Self.anchorPrefix) == true }
        guard !saved.isEmpty else { return }
        var restored: [String] = []
        for anchor in saved {
            let id = String(anchor.name!.dropFirst(Self.anchorPrefix.count))
            guard ObjectProfile.all.contains(where: { $0.id == id }), anchors[id] == nil else { continue }
            anchors[id] = anchor
            placedObjectIDs.insert(id)
            nodes[id]?.simdWorldPosition = SpatialMath.position(anchor.transform)
            nodes[id]?.isHidden = false
            restored.append(ObjectProfile.profile(id).name)
        }
        guard !restored.isEmpty else { return }
        restoringRoom = false
        applySavedRelocations()
        selectObject()
        roomStatus = "Room recognised: \(restored.joined(separator: " and ")) restored."
        status = "Room recognised. Face the figurine you want to start with and tap Start conversation. Tap a figurine on screen to re-place it."
    }

    /// Positions set by voice in the pocket ("I'm putting you here"), kept in the saved room's coordinates.
    func keepRelocations(_ moves: [String: SIMD3<Float>]) {
        guard !moves.isEmpty else { return }
        var stored = UserDefaults.standard.dictionary(forKey: "relocations") as? [String: [Float]] ?? [:]
        for (id, p) in moves { stored[id] = [p.x, p.y, p.z] }
        UserDefaults.standard.set(stored, forKey: "relocations")
    }

    private func applySavedRelocations() {
        guard let view, let stored = UserDefaults.standard.dictionary(forKey: "relocations") as? [String: [Float]] else { return }
        // Build 71: moves made by voice are no longer carried into the next conversation. Every take starts with the
        // figurines back at their starting spots (the room scan and the photos show them there); a move lasts one run.
        _ = view; _ = stored
        UserDefaults.standard.removeObject(forKey: "relocations")
    }

    private func clearRelocation(_ id: String) {
        guard var stored = UserDefaults.standard.dictionary(forKey: "relocations") as? [String: [Float]] else { return }
        stored[id] = nil
        UserDefaults.standard.set(stored, forKey: "relocations")
    }

    func updateSourceHeight() {
        heights[selectedObjectID] = voiceHeight
        guard let base = surfacePoint, let view else { return }
        setSourcePoint(base + SIMD3<Float>(0, Float(voiceHeight), 0), in: view)
    }

    private func setSourcePoint(_ point: SIMD3<Float>, in view: ARSCNView) {
        if let previous = sourceAnchor { view.session.remove(anchor: previous) }
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(point.x, point.y, point.z, 1)
        let anchor = ARAnchor(name: Self.anchorPrefix + selectedObjectID, transform: transform)
        sourceAnchor = anchor; sourcePoint = point
        anchors[selectedObjectID] = anchor
        placedObjectIDs.insert(selectedObjectID)
        view.session.add(anchor: anchor)
        sourceNode.simdWorldPosition = point; sourceNode.isHidden = false
        hasSource = true
    }

    func calibrate(then completion: (() -> Void)? = nil) {
        guard hasSource, worldNormal, now - lastFace < 0.25, now - lastMotion < 0.75 else {
            status = "Calibration needs a placed source, a visible face, stable world tracking and live AirPods motion."
            return
        }
        guard !isCalibrating else { return }
        pauseAudio(nil)
        isCalibrating = true
        var seconds = 3
        status = "Hold the phone up in front of you so it sees your face. Starting in 3…"
        saveRoom()
        calibrationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
            guard let self else { timer.invalidate(); return }
            seconds -= 1
            if seconds > 0 { self.status = "Hold still. Starting in \(seconds)…"; return }
            timer.invalidate(); self.calibrationTimer = nil; self.isCalibrating = false
            guard let face = self.faceTransform, let yaw = self.currentYaw,
                  self.now - self.lastFace < 0.25, self.now - self.lastMotion < 0.75, self.worldNormal else {
                self.status = "Calibration lost tracking. Bring your face into view and try again."
                return
            }
            self.referenceYaw = yaw
            self.referenceHeading = SpatialMath.heading(SpatialMath.faceForward(face))
            self.calibrated = true
            self.status = "Calibrated. Press Listen, then try a small sideways step or approach while both cameras retain a useful view."
            completion?()
            }
        }
    }

    private var readinessProblem: String? {
        if !isStarted { return "Start tracking first." }
        if !hasSource { return "Place the source at the object first." }
        if !worldNormal || now - lastFrame > 0.4 { return "World tracking is not stable." }
        if now - lastFace > 0.25 { return "Your face is outside the front camera’s view." }
        if now - lastMotion > 0.75 { return "AirPods motion is stale or unavailable." }
        if !calibrated { return "Calibrate facing the figurine first." }
        if let source = sourcePoint, let listener = listenerPoint {
            let distance = simd_distance(source, listener)
            if distance < 0.2 || distance > 8 { return "Outside the prototype’s 0.2–8 m audio range." }
        }
        return nil
    }

    func togglePlayback() {
        if isPlaying { pauseAudio(nil); return }
        pauseAudio(nil)
        if anchored, let problem = readinessProblem { status = problem; return }
        refreshRoute()
        guard AudioSessionController.shared.hasHeadphoneOutput else { status = "Choose your AirPods as the iPhone audio output first."; return }
        do {
            if audio == nil { audio = try PhoneAudio(measureLevel: true) }
            applyAudioSettings()
            updateGeometry()
            try audio!.play(); isPlaying = true
            status = "Listening to the local test recording. Keep the phone uncovered and your face visible."
        } catch {
            status = "Audio error: \(error.localizedDescription)"
            audio = nil; isPlaying = false
        }
    }

    func applyAudioSettings() {
        audio?.anchored = anchored; audio?.roomCues = roomCues
        audio?.compensate = compensate; audio?.volume = Float(volume)
        if anchored, isPlaying, let problem = readinessProblem { pauseAudio(problem) }
    }

    private func pauseAudio(_ reason: String?) {
        interactionID = UUID()
        conversationTask?.cancel()
        conversationTask = nil
        speechRenderer.cancel()
        conversation.cancelCapture()
        conversation.phase = .idle
        audio?.stop(); isPlaying = false
        if let reason { status = reason }
    }

    func startQuestion() {
        conversation.refreshAvailability()
        guard conversation.modelAvailable else { status = conversation.modelStatus; return }
        if anchored, let problem = readinessProblem { status = problem; return }
        pauseAudio(nil)
        audio?.suspend()
        let id = interactionID
        conversationTask = Task { [weak self] in
            guard let self, self.interactionID == id, !Task.isCancelled else { return }
            do {
                try await self.conversation.startListening()
                guard self.interactionID == id, !Task.isCancelled else { return }
                self.status = "Listening through the AirPods microphone. Tap Finish & reply when you finish speaking."
            } catch {
                guard self.interactionID == id else { return }
                self.conversation.cancelCapture()
                self.conversation.phase = .idle
                self.status = "Speech input: \(error.localizedDescription)"
            }
        }
    }

    func finishQuestion() {
        guard conversation.phase == .listening else { return }
        let id = interactionID
        conversationTask = Task { [weak self] in
            guard let self, self.interactionID == id, !Task.isCancelled else { return }
            let text = await self.conversation.finishListening()
            guard self.interactionID == id, !Task.isCancelled else { return }
            guard !text.isEmpty else { self.status = "No words captured. Try again or type a question."; return }
            self.sendQuestion()
        }
    }

    func sendQuestion() {
        if anchored, let problem = readinessProblem { status = problem; return }
        guard !conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        pauseAudio(nil)
        let id = interactionID
        let name = objectName
        conversationTask = Task { [weak self] in
            guard let self, self.interactionID == id, !Task.isCancelled else { return }
            do {
                self.status = "Preparing a reply on this iPhone…"
                let reply = try await self.conversation.answer(as: name)
                guard self.interactionID == id, !Task.isCancelled else { return }
                try await self.prepareReply(reply, id: id)
            } catch {
                guard self.interactionID == id else { return }
                self.conversation.phase = .idle
                self.status = "Conversation: \(error.localizedDescription)"
            }
        }
    }

    func replayReply() {
        guard !conversation.reply.isEmpty else { return }
        if anchored, let problem = readinessProblem { status = problem; return }
        pauseAudio(nil)
        let id = interactionID
        conversationTask = Task { [weak self] in
            guard let self, self.interactionID == id, !Task.isCancelled else { return }
            do {
                if let buffer = self.lastReplyBuffer, self.lastReplyVoiceID == self.conversation.selectedVoice {
                    try self.playReply(buffer, id: id)
                } else {
                    try await self.prepareReply(self.conversation.reply, id: id)
                }
            } catch {
                guard self.interactionID == id else { return }
                self.conversation.phase = .idle
                self.status = "Reply playback: \(error.localizedDescription)"
            }
        }
    }

    private func prepareReply(_ text: String, id: UUID) async throws {
        conversation.phase = .preparingVoice
        lastReplyBuffer = nil
        lastReplyVoiceID = nil
        if audio == nil { audio = try PhoneAudio(measureLevel: true) }
        let voice = conversation.selectedVoice
        let buffer = try await speechRenderer.render(text, voiceID: voice, format: audio!.speechFormat)
        guard interactionID == id, !Task.isCancelled else { return }
        lastReplyBuffer = buffer
        lastReplyVoiceID = voice
        try playReply(buffer, id: id)
    }

    private func playReply(_ buffer: AVAudioPCMBuffer, id: UUID) throws {
        if anchored, let problem = readinessProblem {
            conversation.phase = .idle
            status = "Reply ready. \(problem) Restore tracking, then tap Replay reply."
            return
        }
        guard AudioSessionController.shared.hasHeadphoneOutput else {
            conversation.phase = .idle
            status = "Reply ready. Choose your AirPods output, then tap Replay reply."
            return
        }
        applyAudioSettings()
        updateGeometry()
        try audio!.play(buffer, completion: { [weak self] in
            guard let self, self.interactionID == id else { return }
            self.isPlaying = false
            self.conversation.phase = .idle
            self.status = "Your turn. Ask a follow-up, or switch playback mode and replay this answer."
        })
        conversation.phase = .speaking
        isPlaying = true
        status = "Speaking from the object. Tap Interrupt or Speak to take your turn."
    }

    func interrupt() { pauseAudio("Stopped. You can ask another question or replay the answer.") }

    func resetConversation() {
        pauseAudio(nil)
        conversation.reset()
        lastReplyBuffer = nil
        lastReplyVoiceID = nil
        status = "New conversation. Recent questions and replies cleared."
    }

    func pauseInteraction() {
        if isPlaying || conversation.phase == .listening { pauseAudio("Interaction paused. Return to the app to continue.") }
    }

    private func refreshRoute() {
        outputName = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portName }.joined(separator: ", ")
    }

    private func checkFreshness() {
        guard isStarted else { return }
        if now - lastFrame > 0.4 {
            canPlaceObject = false
            surfaceStatus = "Camera updates paused. Keep the app open and the cameras uncovered."
        }
        if now - lastMotion > 0.75 { motionStatus = "AirPods motion unavailable" }
        if now - lastFace > 0.25 { headStatus = "Face position unavailable" }
        if anchored, isPlaying, let problem = readinessProblem {
            pauseAudio("Playback paused: \(problem) Press Listen after tracking returns.")
        }
        let latency = AVAudioSession.sharedInstance().outputLatency * 1000
        diagnostics = "Orientation: AirPods yaw + optical pitch/roll. Head centre: face-anchor approximation. Output latency reported by iOS: \(Int(latency)) ms. Room preset is unmeasured. Compensation is gain only, capped at +6 dB."
    }

    private var lastPocketTrackingText = ""

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard isStarted else { return }
        // Build 44: during a worn-camera conversation, only the camera position matters.
        if pocketActive {
            guard cameraInPocket, let sink = cameraSink else { return }
            let text: String, normal: Bool
            switch frame.camera.trackingState {
            case .normal: text = "normal"; normal = true
            case .limited(let reason): text = "limited (\(reason))"; normal = false
            case .notAvailable: text = "not available"; normal = false
            }
            let t = frame.camera.transform
            let position = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
            let viewing = -SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z)
            sink(position, viewing, text, normal)
            return
        }
        lastFrame = now
        let wasNormal = worldNormal
        let newWorldStatus: String
        switch frame.camera.trackingState {
        case .normal: worldNormal = true; newWorldStatus = "World tracking normal"
        case .limited(let reason): worldNormal = false; newWorldStatus = "World tracking limited: \(reason)"
        case .notAvailable: worldNormal = false; newWorldStatus = "World tracking unavailable"
        }
        if wasNormal && !worldNormal {
            calibrated = false; referenceYaw = nil; referenceHeading = nil
            pauseAudio("World tracking became limited. Check the object marker and recalibrate when tracking returns.")
        }
        if worldStatus != newWorldStatus { worldStatus = newWorldStatus }
        if restoringRoom, worldNormal { restoreSavedAnchors(frame) }
        if frame.timestamp - lastSurfaceCheck >= 0.1 || !worldNormal {
            lastSurfaceCheck = frame.timestamp
            updateSurfaceStatus(frame)
        }
        for (objectID, anchor) in anchors where objectID != selectedObjectID {
            if let updated = frame.anchors.first(where: { $0.identifier == anchor.identifier }) {
                nodes[objectID]?.simdWorldPosition = SpatialMath.position(updated.transform)
            }
        }
        if let id = sourceAnchor?.identifier, let updated = frame.anchors.first(where: { $0.identifier == id }) {
            sourcePoint = SpatialMath.position(updated.transform)
            if let point = sourcePoint {
                sourceNode.simdWorldPosition = point
                if surfacePoint != nil {
                    surfacePoint = point - SIMD3<Float>(0, Float(voiceHeight), 0)
                }
            }
        }
        guard worldNormal, let face = frame.anchors.compactMap({ $0 as? ARFaceAnchor }).first(where: { $0.isTracked }) else { return }
        let rawPosition = SpatialMath.position(face.transform)
        guard rawPosition.x.isFinite, rawPosition.y.isFinite, rawPosition.z.isFinite else { return }
        let gap = now - lastFace
        faceTransform = face.transform
        let dt = max(0.001, min(0.1, frame.timestamp - previousFrameTime))
        previousFrameTime = frame.timestamp
        if let old = listenerPoint, gap < 0.25 {
            if simd_distance(old, rawPosition) > 0.4 {
                pauseAudio("Head position jumped. Check the object marker and recalibrate before continuing.")
                calibrated = false
            }
            let alpha = Float(dt / (0.04 + dt))
            listenerPoint = old + (rawPosition - old) * alpha
        } else { listenerPoint = rawPosition }
        lastFace = now
        if headStatus != "Head position measured from visible face" { headStatus = "Head position measured from visible face" }
        updateGeometry()
    }

    private func updateGeometry() {
        guard let source = sourcePoint, let listener = listenerPoint, let face = faceTransform else { return }
        let distance = simd_distance(source, listener)
        let newDistance = String(format: "%.1f m", distance)
        if distanceText != newDistance { distanceText = newDistance }
        guard let yaw = currentYaw, let baseYaw = referenceYaw, let baseHeading = referenceHeading,
              now - lastFace < 0.25, now - lastMotion < 0.75, worldNormal else { return }
        let opticalForward = SpatialMath.faceForward(face)
        let pitch = asin(max(-1, min(1, opticalForward.y)))
        let heading = SpatialMath.headphoneHeading(referenceWorld: baseHeading, referenceYaw: baseYaw,
                                                   currentYaw: yaw, reversed: reverseYaw)
        let forward = SpatialMath.forward(heading: heading, pitch: pitch)
        let up = SpatialMath.up(orthogonalTo: forward, opticalUp: SpatialMath.faceUp(face))
        guard distance >= 0.2, distance <= 8 else {
            if isPlaying && anchored { pauseAudio("Outside the prototype’s 0.2–8 m audio range.") }
            return
        }
        audio?.update(source: source, listener: listener, forward: forward, up: up)
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        pauseAudio("Camera tracking failed: \(error.localizedDescription). Stop and restart tracking.")
        worldNormal = false
        canPlaceObject = false
        surfaceStatus = "Camera tracking failed. Stop and restart tracking."
    }

    func sessionWasInterrupted(_ session: ARSession) {
        worldNormal = false
        canPlaceObject = false
        surfaceStatus = "Camera tracking interrupted. Stop and restart tracking."
        pauseAudio("Camera tracking was interrupted. Stop and restart before continuing.")
    }
    func sessionInterruptionEnded(_ session: ARSession) { calibrated = false; status = "Tracking was interrupted. Stop, restart, replace the object source and recalibrate." }
    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) { motionStatus = "AirPods connected; waiting for motion" }
    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        lastMotion = -.infinity; calibrated = false
        pauseAudio("AirPods disconnected. Reconnect and recalibrate.")
    }
}

// MARK: Room scan (build 69)

/// What a room scan exports: RoomPlan's own description of each scanned space (walls, doors, windows, stairs and
/// furniture boxes with their category, size and pose), in the AR world frame the figurines were placed in.
struct RoomScanExport: Codable {
    let schemaVersion: Int
    let build: String
    let savedAt: Date
    /// Figurine positions in the same frame when the scan was saved (x, y, z metres).
    let figurines: [String: [Double]]
    /// Whether this session was started from the saved room (then later sessions that recognise it share the frame).
    let restoredFromSavedRoom: Bool
    let rooms: [CapturedRoom]
    /// Build 70: how each scan ended (length, finished by you or stopped by RoomPlan, and any error).
    var log: [String]? = nil
}

extension ExperienceModel: @preconcurrency RoomCaptureSessionDelegate {
    static let roomScanName = "pocket-room-scan.json"
    static var roomScanURL: URL { FileManager.default.temporaryDirectory.appendingPathComponent(roomScanName) }
    static var hasRoomScan: Bool { FileManager.default.fileExists(atPath: roomScanURL.path) }
    static var supportsRoomScan: Bool { RoomCaptureSession.isSupported }

    /// Starts scanning with the phone in your hand. Walk slowly through every room you will walk in (stairs included);
    /// tap Finish scan when done. Each scan is added to the export; tap Scan again for another floor.
    func startRoomScan() {
        guard let view, isStarted, !isScanningRoom, !pocketActive, Self.supportsRoomScan else { return }
        let capture = RoomCaptureSession(arSession: view.session)
        capture.delegate = self
        roomCapture = capture
        isScanningRoom = true
        canFinishScan = false
        finishRequested = false
        scanStartedAt = Date()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.isScanningRoom == true { self?.canFinishScan = true }
        }
        roomScanStatus = "Scanning. Walk slowly, phone up, pointing at walls and furniture. Tap Finish scan when done."
        capture.run(configuration: RoomCaptureSession.Configuration())
    }

    func finishRoomScan() {
        guard isScanningRoom, canFinishScan, let roomCapture else { return }
        finishRequested = true
        roomScanStatus = "Finishing the scan…"
        roomCapture.stop(pauseARSession: false)
    }

    func clearRoomScans() {
        scannedRooms = []; scanLog = []
        try? FileManager.default.removeItem(at: Self.roomScanURL)
        roomScanStatus = "Room scans cleared."
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        guard isScanningRoom else { return }
        let text: String
        switch instruction {
        case .moveCloseToWall: text = "Move closer to the wall."
        case .moveAwayFromWall: text = "Move away from the wall."
        case .slowDown: text = "Slow down."
        case .turnOnLight: text = "More light, please."
        case .lowTexture: text = "Point at something with more detail."
        default: text = "Scanning. Tap Finish scan when every room is covered."
        }
        roomScanStatus = text
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        let seconds = scanStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        let why: String
        if let error { why = "stopped by RoomPlan: \(error.localizedDescription) (\((error as NSError).domain) \((error as NSError).code))" }
        else if finishRequested { why = "finished by you" }
        else { why = "stopped by RoomPlan without an error" }
        scanLog.append(String(format: "scan %d: %.0f s, %@", scanLog.count + 1, seconds, why))
        let note = finishRequested && error == nil ? "" : " — \(why), after \(Int(seconds)) s"
        canFinishScan = false
        // Back to the app's own tracking on the same session, without a reset: the world frame and anchors stay.
        view?.session.delegate = self
        view?.session.delegateQueue = .main
        view?.session.run(Self.trackingConfiguration())
        roomCapture = nil
        // Build 70: a scan RoomPlan stopped by itself is logged but not kept, so a retry starts clean.
        guard finishRequested, error == nil else {
            isScanningRoom = false
            try? writeRoomScan()
            roomScanStatus = "Scan not kept\(note). Tap Scan the room to try again, and tell Claude this line."
            return
        }
        Task { @MainActor in
            do {
                let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
                scannedRooms.append(room)
                try writeRoomScan()
                isScanningRoom = false
                roomScanStatus = "Scan \(scannedRooms.count) saved after \(Int(seconds)) s: \(room.walls.count) walls, \(room.objects.count) pieces of furniture, \(room.doors.count + room.openings.count) doors or openings\(note). Scan again to add another floor."
            } catch {
                isScanningRoom = false
                scanLog.append("scan \(scanLog.count) could not be built: \((error as NSError).domain) \((error as NSError).code)")
                roomScanStatus = "Scan could not be built\(note): \((error as NSError).domain) \((error as NSError).code). Try again more slowly."
            }
        }
    }

    private func writeRoomScan() throws {
        var figurines: [String: [Double]] = [:]
        for (id, anchor) in anchors {
            let p = anchor.transform.columns.3
            figurines[id] = [Double(p.x), Double(p.y), Double(p.z)]
        }
        let export = RoomScanExport(schemaVersion: 1,
                                    build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
                                    savedAt: Date(), figurines: figurines, restoredFromSavedRoom: restoringRoom || Self.hasSavedRoom,
                                    rooms: scannedRooms, log: scanLog)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(export).write(to: Self.roomScanURL, options: .atomic)
    }
}
