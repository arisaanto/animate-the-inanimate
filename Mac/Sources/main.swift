import Cocoa
import AVFoundation
import CoreMotion
import CoreAudio

// Horizontal rotation is deliberate for this first acoustic proof. No position is inferred.
func wrapped(_ radians: Double) -> Double { atan2(sin(radians), cos(radians)) }

func outputDeviceName() -> String {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var device = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return "Unknown output" }
    address.mSelector = kAudioObjectPropertyName
    var name: CFString?
    size = UInt32(MemoryLayout<CFString?>.size)
    let status = withUnsafeMutablePointer(to: &name) { pointer in
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
    }
    guard status == noErr, let name else { return "Unknown output" }
    return name as String
}

func loadSpeech() throws -> AVAudioPCMBuffer {
    guard let url = Bundle.main.url(forResource: "speech", withExtension: "aiff") else {
        throw NSError(domain: "Alexander", code: 1, userInfo: [NSLocalizedDescriptionKey: "The speech sample is missing. Rebuild the app."])
    }
    let file = try AVAudioFile(forReading: url)
    guard file.processingFormat.channelCount == 1,
          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
        throw NSError(domain: "Alexander", code: 2, userInfo: [NSLocalizedDescriptionKey: "The speech sample must be mono PCM audio."])
    }
    try file.read(into: buffer)
    return buffer
}

final class AudioProof {
    let engine = AVAudioEngine()
    let environment = AVAudioEnvironmentNode()
    let spatial = AVAudioPlayerNode()
    let ordinary = AVAudioPlayerNode()
    let speech: AVAudioPCMBuffer
    var anchored = false
    var playing = false
    var master: Float = 0.3
    var ordinaryMatch: Float = 1
    var hrtfName = ""
    var onConfigurationChange: (() -> Void)?
    private var observer: NSObjectProtocol?

    init(speech: AVAudioPCMBuffer, offline: Bool = false) throws {
        self.speech = speech
        engine.attach(environment); engine.attach(spatial); engine.attach(ordinary)
        let stereo = AVAudioFormat(standardFormatWithSampleRate: speech.format.sampleRate, channels: 2)!
        engine.connect(spatial, to: environment, format: speech.format)
        engine.connect(environment, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: stereo)
        engine.connect(ordinary, to: engine.mainMixerNode, fromBus: 0, toBus: 1, format: speech.format)
        environment.outputType = .headphones
        environment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        environment.listenerVectorOrientation = AVAudio3DVectorOrientation(
            forward: AVAudio3DVector(x: 0, y: 0, z: -1), up: AVAudio3DVector(x: 0, y: 1, z: 0))
        // Keep direct level constant in this first comparison; source is fixed one meter ahead.
        environment.distanceAttenuationParameters.rolloffFactor = 0
        environment.reverbParameters.enable = false
        spatial.position = AVAudio3DPoint(x: 0, y: 0, z: -1)
        spatial.sourceMode = .spatializeIfMono
        let available = environment.applicableRenderingAlgorithms.map { $0.intValue }
        if available.contains(AVAudio3DMixingRenderingAlgorithm.HRTFHQ.rawValue) {
            spatial.renderingAlgorithm = .HRTFHQ; hrtfName = "HRTF HQ"
        } else if available.contains(AVAudio3DMixingRenderingAlgorithm.HRTF.rawValue) {
            spatial.renderingAlgorithm = .HRTF; hrtfName = "HRTF"
        } else {
            throw NSError(domain: "Alexander", code: 3, userInfo: [NSLocalizedDescriptionKey: "Binaural HRTF rendering is unavailable for this audio configuration."])
        }
        if offline {
            try engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 1024)
        } else {
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                object: engine, queue: .main) { [weak self] _ in
                self?.stop(); self?.onConfigurationChange?()
            }
        }
        applyGains()
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    func applyGains() {
        let scale = max(1, ordinaryMatch)
        spatial.volume = anchored ? 1 / scale : 0
        ordinary.volume = anchored ? 0 : ordinaryMatch / scale
        engine.mainMixerNode.outputVolume = master
    }
    func setHeadYaw(_ clockwise: Double) {
        environment.listenerVectorOrientation = AVAudio3DVectorOrientation(
            forward: AVAudio3DVector(x: Float(sin(clockwise)), y: 0, z: Float(-cos(clockwise))),
            up: AVAudio3DVector(x: 0, y: 1, z: 0))
    }
    func setSource(distance: Float, height: Float) {
        spatial.position = AVAudio3DPoint(x: 0, y: height, z: -distance)
    }
    func play() throws {
        if !engine.isRunning { engine.prepare(); try engine.start() }
        spatial.stop(); ordinary.stop()
        spatial.scheduleBuffer(speech, at: nil, options: .loops)
        ordinary.scheduleBuffer(speech, at: nil, options: .loops)
        let time = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.1))
        spatial.play(at: time); ordinary.play(at: time)
        playing = true
    }
    func stop() { spatial.stop(); ordinary.stop(); playing = false }
}

// Offline rendering verifies actual channel output without playing audio or reading sensors.
func renderMetrics(speech: AVAudioPCMBuffer, anchored: Bool, yaw: Double,
                   outputURL: URL? = nil, ordinaryGain: Float = 1) throws -> (Double, Double) {
    let proof = try AudioProof(speech: speech, offline: true)
    proof.anchored = anchored
    proof.master = outputURL == nil ? 1 : 0.65
    proof.ordinaryMatch = ordinaryGain
    proof.applyGains()
    proof.setHeadYaw(yaw)
    try proof.engine.start()
    proof.spatial.scheduleBuffer(speech, at: nil, options: .loops)
    proof.ordinary.scheduleBuffer(speech, at: nil, options: .loops)
    proof.spatial.play(); proof.ordinary.play()
    let buffer = AVAudioPCMBuffer(pcmFormat: proof.engine.manualRenderingFormat, frameCapacity: 1024)!
    let output = try outputURL.map { url in
        try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: buffer.format.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    let target = Int(speech.frameLength)
    var rendered = 0, attempts = 0, left = 0.0, right = 0.0
    while rendered < target && attempts < target / 64 + 100 {
        attempts += 1
        let count = AVAudioFrameCount(min(1024, target - rendered))
        let status = try proof.engine.renderOffline(count, to: buffer)
        if status == .success {
            try output?.write(from: buffer)
            guard let channels = buffer.floatChannelData else { throw NSError(domain: "Alexander", code: 4) }
            for i in 0..<Int(buffer.frameLength) {
                left += Double(channels[0][i]) * Double(channels[0][i])
                right += Double(channels[1][i]) * Double(channels[1][i])
            }
            rendered += Int(buffer.frameLength)
        } else if status == .error { throw NSError(domain: "Alexander", code: 5) }
    }
    proof.engine.stop()
    guard rendered == target else { throw NSError(domain: "Alexander", code: 6, userInfo: [NSLocalizedDescriptionKey: "Offline rendering did not finish."]) }
    return (sqrt(left / Double(rendered)), sqrt(right / Double(rendered)))
}

func exportComparison(to directory: URL) throws {
    let variants = [
        ("ordinary.wav", false, 0.0),
        ("source-left.wav", true, Double.pi / 3),
        ("source-right.wav", true, -Double.pi / 3)
    ]
    guard variants.allSatisfy({ !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.0).path) }) else {
        throw NSError(domain: "Alexander", code: 8,
                      userInfo: [NSLocalizedDescriptionKey: "Choose a directory without existing comparison files."])
    }
    let speech = try loadSpeech()
    let ordinary = try renderMetrics(speech: speech, anchored: false, yaw: 0)
    let front = try renderMetrics(speech: speech, anchored: true, yaw: 0)
    let gain = Float(sqrt((front.0 * front.0 + front.1 * front.1) / (ordinary.0 * ordinary.0 + ordinary.1 * ordinary.1)))
    for (filename, anchored, yaw) in variants {
        _ = try renderMetrics(speech: speech, anchored: anchored, yaw: yaw,
                              outputURL: directory.appendingPathComponent(filename),
                              ordinaryGain: anchored ? 1 : gain)
    }
}

final class PositionView: NSView {
    var yaw = 0.0 { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: 560, height: 120) }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let center = NSPoint(x: bounds.midX, y: 35)
        let source = NSPoint(x: center.x, y: 105)
        NSColor.separatorColor.setStroke()
        let line = NSBezierPath(); line.move(to: center); line.line(to: source); line.stroke()
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: source.x-6, y: source.y-6, width: 12, height: 12)).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
        ("Alexander · fixed" as NSString).draw(at: NSPoint(x: center.x+16,y: 98), withAttributes: attrs)
        NSColor.windowBackgroundColor.setFill()
        let head = NSBezierPath(ovalIn: NSRect(x:center.x-14,y:center.y-14,width:28,height:28)); head.fill()
        NSColor.labelColor.setStroke(); head.lineWidth = 1.5; head.stroke()
        let end = NSPoint(x:center.x+sin(yaw)*40,y:center.y+cos(yaw)*40)
        let arrow = NSBezierPath(); arrow.move(to: center); arrow.line(to:end)
        arrow.move(to: NSPoint(x:end.x-sin(yaw)*8+cos(yaw)*5,y:end.y-cos(yaw)*8-sin(yaw)*5))
        arrow.line(to:end); arrow.line(to:NSPoint(x:end.x-sin(yaw)*8-cos(yaw)*5,y:end.y-cos(yaw)*8+sin(yaw)*5))
        arrow.lineWidth=2; arrow.stroke()
        ("You · turning in place" as NSString).draw(at:NSPoint(x:center.x+22,y:14),withAttributes:attrs)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, CMHeadphoneMotionManagerDelegate {
    var window: NSWindow!
    let motion = CMHeadphoneMotionManager()
    var audio: AudioProof?
    var speech: AVAudioPCMBuffer?
    var referenceYaw: Double?
    var currentYaw: Double?
    var lastMotion = Date.distantPast
    var lastMotionTimestamp: TimeInterval?
    var rate = 0.0
    var trackingRequested = false
    var calibrated = false
    var lastError: String?
    var timer: Timer?
    var calibrationTimer: Timer?
    var sourceDistance: Float = 1
    var sourceHeight: Float = 0
    let distanceValue = NSTextField(labelWithString: "1.0 m")
    let heightValue = NSTextField(labelWithString: "0.0 m")
    let tracking = NSTextField(labelWithString: "Tracking has not started.")
    let output = NSTextField(labelWithString: "")
    let heading = NSTextField(labelWithString: "Face Alexander, then calibrate.")
    let message = NSTextField(wrappingLabelWithString: "")
    let scope = NSTextField(wrappingLabelWithString: "Alexander is the first test object. Stay in one place; head turns are tracked. Set the figurine’s distance and height relative to your ears, then calibrate while facing it.")
    let map = PositionView()
    let modes = NSSegmentedControl(labels: ["Ordinary headphones", "Anchored at Alexander"], trackingMode: .selectOne, target: nil, action: nil)
    let playButton = NSButton(title: "Play sample", target: nil, action: nil)
    let calibrationButton = NSButton(title: "Calibrate in 3 seconds (C)", target: nil, action: nil)
    let reverse = NSButton(checkboxWithTitle: "Reverse yaw direction if the on-screen arrow turns the wrong way", target: nil, action: nil)

    func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        return field
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        window = NSWindow(contentRect: NSRect(x:0,y:0,width:720,height:730), styleMask:[.titled,.closable,.miniaturizable], backing:.buffered, defer:false)
        window.title = "Animate the Inanimate — Acoustic Test"
        let root = NSStackView(); root.orientation = .vertical; root.alignment = .leading; root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!; content.addSubview(root)
        NSLayoutConstraint.activate([root.leadingAnchor.constraint(equalTo: content.leadingAnchor,constant:28),root.trailingAnchor.constraint(equalTo:content.trailingAnchor,constant:-28),root.topAnchor.constraint(equalTo:content.topAnchor,constant:24)])
        root.addArrangedSubview(label("Animate the Inanimate",size:28,weight:.semibold))
        root.addArrangedSubview(label("Acoustic proof · Alexander figurine",size:15))
        scope.textColor = .secondaryLabelColor; root.addArrangedSubview(scope)
        root.addArrangedSubview(label("1. Wear your AirPods and choose them as the Mac’s sound output. Turn off the Mac’s extra Spatial Audio / Spatialize Stereo effect for this app.",size:13))
        output.font = .monospacedSystemFont(ofSize:12,weight:.regular); root.addArrangedSubview(output)
        root.addArrangedSubview(label("2. Start tracking. Press Calibrate, then face the actual figurine during the countdown. The laptop can be elsewhere.",size:13))
        let trackButton = NSButton(title:"Start AirPods tracking",target:self,action:#selector(startTracking))
        calibrationButton.target=self; calibrationButton.action=#selector(calibrate)
        calibrationButton.keyEquivalent="c"; calibrationButton.keyEquivalentModifierMask=[]
        calibrationButton.isEnabled=false
        let buttons=NSStackView(views:[trackButton,calibrationButton]); buttons.spacing=10; root.addArrangedSubview(buttons)
        tracking.font = .monospacedSystemFont(ofSize:12,weight:.regular); root.addArrangedSubview(tracking)
        let distance=NSSlider(value:1,minValue:0.3,maxValue:5,target:self,action:#selector(changeDistance(_:)))
        let height=NSSlider(value:0,minValue:-1.5,maxValue:1.5,target:self,action:#selector(changeHeight(_:)))
        distance.widthAnchor.constraint(equalToConstant:110).isActive=true
        height.widthAnchor.constraint(equalToConstant:110).isActive=true
        distanceValue.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        heightValue.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        distanceValue.widthAnchor.constraint(equalToConstant:55).isActive=true
        heightValue.widthAnchor.constraint(equalToConstant:65).isActive=true
        height.toolTip="Figurine above (+) or below (−) your ear height. Distance is horizontal. These values are manually set, not sensed."
        let sourceControls=NSStackView(views:[label("Distance"),distance,distanceValue,label("Height"),height,heightValue]);sourceControls.spacing=9
        root.addArrangedSubview(sourceControls)
        root.addArrangedSubview(map); map.widthAnchor.constraint(equalTo:root.widthAnchor).isActive=true
        heading.font = .monospacedSystemFont(ofSize:13,weight:.medium); root.addArrangedSubview(heading)
        root.addArrangedSubview(label("3. Play the repeating sample. Compare the two modes as you turn sideways and back.",size:13))
        modes.selectedSegment=0; modes.target=self; modes.action=#selector(changeMode)
        root.addArrangedSubview(modes)
        playButton.target=self;playButton.action=#selector(togglePlayback)
        let volume=NSSlider(value:0.3,minValue:0,maxValue:0.8,target:self,action:#selector(changeVolume(_:)))
        volume.widthAnchor.constraint(equalToConstant:160).isActive=true
        let playback=NSStackView(views:[playButton,label("Volume"),volume]);playback.spacing=12; root.addArrangedSubview(playback)
        reverse.target=self;reverse.action=#selector(changeDirection); reverse.font = .systemFont(ofSize:11)
        root.addArrangedSubview(reverse)
        message.textColor = .secondaryLabelColor;message.font = .systemFont(ofSize:12); root.addArrangedSubview(message)
        for view in root.arrangedSubviews where view is NSTextField { view.widthAnchor.constraint(equalTo:root.widthAnchor).isActive=true }
        do {
            speech=try loadSpeech()
            if let url=Bundle.main.url(forResource:"level-match",withExtension:"json"),let data=try? Data(contentsOf:url),let values=try? JSONSerialization.jsonObject(with:data) as? [String:Double],let gain=values["ordinaryGain"] {
                ordinaryGain=Float(gain)
            }
            message.stringValue="Manual object placement · no walking tracking. Height 0 means ear level; negative means below. Local synthetic voice, no recording or network. Level matching was measured at distance 1 m, height 0."
        } catch { message.stringValue=error.localizedDescription;playButton.isEnabled=false }
        motion.delegate=self
        timer=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true) { [weak self] _ in self?.refreshStatus() }
        window.center();window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        refreshStatus()
    }
    var ordinaryGain:Float=1
    func makeMenu() {
        let menu=NSMenu();let appItem=NSMenuItem();menu.addItem(appItem)
        let appMenu=NSMenu();appMenu.addItem(withTitle:"Quit Alexander",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q");appItem.submenu=appMenu;NSApp.mainMenu=menu
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification:Notification) { audio?.stop();motion.stopDeviceMotionUpdates();motion.stopConnectionStatusUpdates();timer?.invalidate();calibrationTimer?.invalidate() }
    @objc func startTracking() {
        trackingRequested=true; lastError=nil
        motion.startConnectionStatusUpdates()
        if !motion.isDeviceMotionActive {
            motion.startDeviceMotionUpdates(to:.main) { [weak self] update,error in
                guard let self else{return}
                if let error { self.lastError=error.localizedDescription;self.refreshStatus();return }
                guard let update else{return}
                self.lastError=nil;self.lastMotion=Date();self.currentYaw=update.attitude.yaw
                if let previous=self.lastMotionTimestamp { let dt=update.timestamp-previous;if dt>0 {self.rate=self.rate==0 ? 1/dt : self.rate*0.9+0.1/dt} }
                self.lastMotionTimestamp=update.timestamp
                self.calibrationButton.isEnabled=self.calibrationTimer==nil;self.updateOrientation()
            }
        }
        refreshStatus()
    }
    @objc func calibrate() {
        guard currentYaw != nil, Date().timeIntervalSince(lastMotion)<1, calibrationTimer==nil else{return}
        var seconds=3
        calibrationButton.isEnabled=false
        heading.stringValue="Face the figurine. Calibrating in 3…"
        calibrationTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] timer in
            guard let self else {timer.invalidate();return}
            seconds -= 1
            if seconds>0 { self.heading.stringValue="Face the figurine. Calibrating in \(seconds)…";return }
            timer.invalidate();self.calibrationTimer=nil
            guard let yaw=self.currentYaw,Date().timeIntervalSince(self.lastMotion)<1 else {
                self.heading.stringValue="Motion unavailable. Reconnect before calibration.";self.refreshStatus();return
            }
            self.referenceYaw=yaw;self.calibrated=true;self.updateOrientation();self.refreshStatus()
        }
    }
    func updateOrientation() {
        guard calibrationTimer==nil,let current=currentYaw,let reference=referenceYaw else{return}
        // Core Motion yaw is positive left. Construct an explicit clockwise-forward vector.
        let clockwise=wrapped(current-reference)*(reverse.state == .on ? 1 : -1)
        audio?.setHeadYaw(clockwise);map.yaw=clockwise
        let degrees=clockwise*180/Double.pi
        heading.stringValue=String(format:"Head: %+.0f° from calibration · source remains fixed",degrees)
    }
    @objc func changeDirection(){updateOrientation()}
    @objc func changeDistance(_ sender:NSSlider) {
        sourceDistance=sender.floatValue;distanceValue.stringValue=String(format:"%.1f m",sourceDistance)
        audio?.setSource(distance:sourceDistance,height:sourceHeight)
    }
    @objc func changeHeight(_ sender:NSSlider) {
        sourceHeight=sender.floatValue;heightValue.stringValue=String(format:"%+.1f m",sourceHeight)
        audio?.setSource(distance:sourceDistance,height:sourceHeight)
    }
    @objc func changeMode() {
        if modes.selectedSegment==1 && (!calibrated || Date().timeIntervalSince(lastMotion)>1) {
            modes.selectedSegment=0
            message.stringValue="Anchored playback needs live motion and calibration. Wear the AirPods, start tracking and face Alexander to calibrate."
            return
        }
        audio?.anchored=modes.selectedSegment==1;audio?.applyGains()
    }
    @objc func changeVolume(_ sender:NSSlider){audio?.master=sender.floatValue;audio?.applyGains();volumeValue=sender.floatValue}
    var volumeValue:Float=0.3
    @objc func togglePlayback() {
        if audio?.playing == true {audio?.stop();playButton.title="Play sample";return}
        guard let speech else{return}
        if modes.selectedSegment==1 && (!calibrated || Date().timeIntervalSince(lastMotion)>1) {changeMode();return}
        // Do not silently play the headphone test through the built-in Mac speakers.
        let route=outputDeviceName().lowercased()
        if route.contains("built-in") || route.contains("macbook") {
            message.stringValue="Choose your AirPods as the Mac’s sound output, then press Play. Current output: \(outputDeviceName()).";return
        }
        do {
            if audio==nil {
                let proof=try AudioProof(speech:speech)
                proof.onConfigurationChange = { [weak self] in self?.audio=nil;self?.playButton.title="Play sample";self?.message.stringValue="Sound output changed. Check the selected device, then play again." }
                audio=proof
            }
            audio!.ordinaryMatch=ordinaryGain;audio!.master=volumeValue;audio!.anchored=modes.selectedSegment==1
            audio!.setSource(distance:sourceDistance,height:sourceHeight)
            updateOrientation();audio!.applyGains();try audio!.play();playButton.title="Stop sample"
            message.stringValue="\(audio!.hrtfName) · manually placed source · dry room · sample repeats. Stay in the calibrated position; walking is not tracked. Head pitch/roll are not tracked yet."
        } catch {message.stringValue="Audio could not start: \(error.localizedDescription)";audio=nil;playButton.title="Play sample"}
    }
    func refreshStatus() {
        output.stringValue="Sound output: \(outputDeviceName())"
        let age=Date().timeIntervalSince(lastMotion)
        if let error=lastError {tracking.stringValue="Motion error: \(error)"}
        else if !trackingRequested {tracking.stringValue="Tracking has not started."}
        else if age<1 {tracking.stringValue=String(format:"Live motion · %.0f updates/s · %@",rate,calibrated ? "calibrated" : "calibration needed")}
        else {tracking.stringValue=motion.isDeviceMotionAvailable ? "Waiting for motion. Wear both AirPods and check Motion & Fitness permission." : "No supported headphone motion available. Connect and wear the AirPods, then start tracking."}
        calibrationButton.isEnabled=age<1 && calibrationTimer==nil
        if age>=1 && calibrated {
            if modes.selectedSegment==1 { audio?.stop();playButton.title="Play sample" }
            referenceYaw=nil;calibrated=false;modes.selectedSegment=0
            message.stringValue="Motion stopped. Reconnect and recalibrate before using anchored mode."
        }
    }
    func headphoneMotionManagerDidConnect(_ manager:CMHeadphoneMotionManager){refreshStatus()}
    func headphoneMotionManagerDidDisconnect(_ manager:CMHeadphoneMotionManager){
        referenceYaw=nil;calibrated=false;currentYaw=nil;lastMotion = .distantPast;refreshStatus()
    }
}

if CommandLine.arguments.dropFirst().first == "--export-comparison" {
    guard CommandLine.arguments.count == 3 else {
        fputs("Usage: AlexanderAudioTest --export-comparison EXISTING_DIRECTORY\n", stderr)
        exit(2)
    }
    do {
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try exportComparison(to: directory)
    } catch {
        fputs("Audio export failed: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
} else if CommandLine.arguments.contains("--self-test") {
    do {
        let speech=try loadSpeech()
        let ordinary=try renderMetrics(speech:speech,anchored:false,yaw:0)
        let front=try renderMetrics(speech:speech,anchored:true,yaw:0)
        let rightTurn=try renderMetrics(speech:speech,anchored:true,yaw:Double.pi/2)
        let leftTurn=try renderMetrics(speech:speech,anchored:true,yaw:-Double.pi/2)
        guard ordinary.0>0.0001,front.0>0.0001,rightTurn.0>rightTurn.1,leftTurn.1>leftTurn.0 else {
            throw NSError(domain:"Alexander",code:7,userInfo:[NSLocalizedDescriptionKey:"Directional audio verification failed."])
        }
        let gain=sqrt((front.0*front.0+front.1*front.1)/(ordinary.0*ordinary.0+ordinary.1*ordinary.1))
        let result:[String:Any] = ["ordinaryGain":gain,"ordinaryRMS":[ordinary.0,ordinary.1],"frontRMS":[front.0,front.1],"rightTurnRMS":[rightTurn.0,rightTurn.1],"leftTurnRMS":[leftTurn.0,leftTurn.1],"status":"passed","note":"Offline rendering only; live AirPods tracking and perceptual externalization require the listener."]
        let data=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys])
        FileHandle.standardOutput.write(data);FileHandle.standardOutput.write(Data("\n".utf8))
    } catch {fputs("Self-test failed: \(error)\n",stderr);exit(1)}
} else {
    let app=NSApplication.shared;let delegate=AppDelegate();app.delegate=delegate;app.setActivationPolicy(.regular);app.run()
}
