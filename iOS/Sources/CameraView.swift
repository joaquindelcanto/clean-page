import SwiftUI
import AVFoundation
import Vision
import CoreMotion

/// Runs the camera, finds the page in the live picture, watches the phone's tilt and takes the photo.
final class CameraController: NSObject, ObservableObject {
    enum State { case starting, running, denied, unavailable }

    @Published var state: State = .starting
    @Published var quad: [CGPoint]?                 // page corners, 0...1 across and down the picture as shown
    @Published var holdProgress: Double = 0          // 0...1 towards an automatic photo
    @Published var steady = false
    @Published var tilt = CGPoint.zero               // gravity across and down the screen
    @Published var nearlyFlat = false
    @Published var level = false
    @Published var capturing = false
    @Published var flash = false
    @Published var portrait = true                    // the picture is taller than wide
    /// iPhone: how far to turn the buttons and words so they read the right way up as the phone is turned (0, 90 or
    /// -90 degrees, clockwise), as in Apple's Camera. The screen itself stays upright, and the photo is taken the
    /// way the phone is held: landscape when held sideways. (Dec 22)
    @Published var uiRotation: Double = 0
    @Published var pageSmall = false                 // the page fills little of the frame: closer gives more detail
    var followsDevice = UIDevice.current.userInterfaceIdiom == .phone
    var autoCapture = true
    var onPhoto: ((Data, String) -> Void)?

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "cleanpage.camera")
    private let visionQueue = DispatchQueue(label: "cleanpage.camera.vision")
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let motion = CMMotionManager()
    private var lastAnalysis: CFTimeInterval = 0     // visionQueue only
    private var visionOrientation: CGImagePropertyOrientation = .right   // visionQueue only
    private var rotationAngle: CGFloat = 90
    private var misses = 0
    private var recent: [[CGPoint]] = []          // the last few outlines found, newest last
    private var steadySince: Date?
    private var lastShot = Date.distantPast
    private var phoneStill = true
    private var pendingExtension = "jpg"
    private var configured = false

    static let holdTime = 1.0                          // seconds the page must stay still before an automatic photo
    static let smallHoldTime = 2.5                     // longer while the page is small, to give time to move closer

    func start() {
        startMotion()
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { if ok { self.configure() } else { self.state = .denied } }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    /// Match the camera to how the screen is turned (always portrait on iPhone).
    func setInterfaceOrientation(_ o: UIInterfaceOrientation) {
        let angle: CGFloat
        let vo: CGImagePropertyOrientation
        switch o {
        case .landscapeRight: angle = 0; vo = .up
        case .landscapeLeft: angle = 180; vo = .down
        case .portraitUpsideDown: angle = 270; vo = .left
        default: angle = 90; vo = .right
        }
        rotationAngle = angle
        portrait = angle == 90 || angle == 270
        quad = nil
        visionQueue.async { self.visionOrientation = vo }
        sessionQueue.async {
            if let c = self.photoOutput.connection(with: .video), c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
        }
    }

    var previewAngle: CGFloat { rotationAngle }

    /// The angle the photo is taken at: the screen's, turned the way the phone is held.
    private var photoAngle: CGFloat {
        var a = rotationAngle - CGFloat(uiRotation)
        while a < 0 { a += 360 }
        while a >= 360 { a -= 360 }
        return a
    }

    /// Which way up the phone is held, from gravity (x to the right of the screen, y up it). Like Apple's Camera it
    /// keeps the last direction while the phone lies flat, and changes only once the phone is clearly turned.
    private func followDevice(_ g: CMAcceleration) {
        guard followsDevice, (g.x * g.x + g.y * g.y).squareRoot() > 0.25 else { return }
        let angle = atan2(g.x, -g.y) * 180 / .pi          // 0 upright, 90 turned clockwise, -90 anticlockwise
        guard abs(angle) < 135 else { return }             // upside down: keep the last direction
        let nearest: Double = angle > 45 ? 90 : (angle < -45 ? -90 : 0)
        guard abs(angle - nearest) < 35 else { return }   // near the boundary: wait
        let turn = -nearest                                 // turned clockwise → words turn back anticlockwise
        if turn != uiRotation { withAnimation(.easeInOut(duration: 0.3)) { uiRotation = turn } }
    }

    private func configure() {
        sessionQueue.async {
            if self.configured {
                if !self.session.isRunning { self.session.startRunning() }
                DispatchQueue.main.async { self.state = .running }
                return
            }
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                DispatchQueue.main.async { self.state = .unavailable }
                return
            }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            if self.session.canAddInput(input) { self.session.addInput(input) }
            if self.session.canAddOutput(self.photoOutput) { self.session.addOutput(self.photoOutput) }
            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            self.videoOutput.setSampleBufferDelegate(self, queue: self.visionQueue)
            if self.session.canAddOutput(self.videoOutput) { self.session.addOutput(self.videoOutput) }
            self.photoOutput.maxPhotoQualityPrioritization = .quality
            if let dims = device.activeFormat.supportedMaxPhotoDimensions.last { self.photoOutput.maxPhotoDimensions = dims }
            if let c = self.photoOutput.connection(with: .video), c.isVideoRotationAngleSupported(self.rotationAngle) {
                c.videoRotationAngle = self.rotationAngle
            }
            self.session.commitConfiguration()
            if (try? device.lockForConfiguration()) != nil {
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                device.unlockForConfiguration()
            }
            self.configured = true
            self.session.startRunning()
            DispatchQueue.main.async { self.state = .running }
        }
    }

    private func startMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 20
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self = self, let m = m else { return }
            let g = m.gravity
            self.nearlyFlat = g.z < -0.8                       // camera facing down, as over a page on a table
            self.tilt = CGPoint(x: g.x, y: -g.y)
            self.level = self.nearlyFlat && (g.x * g.x + g.y * g.y).squareRoot() < 0.06
            self.followDevice(g)
            let r = m.rotationRate
            self.phoneStill = (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot() < 0.3
        }
    }

    /// A new outline from the live picture (or none).
    fileprivate func update(_ q: [CGPoint]?) {
        guard state == .running, !capturing else { return }
        let now = Date()
        guard let q = q else {
            misses += 1
            if misses > 3 { quad = nil; steadySince = nil; steady = false; holdProgress = 0 }
            return
        }
        misses = 0
        recent.append(q)
        if recent.count > 6 { recent.removeFirst() }
        let area = Engine.polygonArea(q)
        if pageSmall ? area > 0.45 : area < 0.38 { pageSmall.toggle() }
        if let old = quad, old.count == 4 {
            var moved: CGFloat = 0
            for i in 0..<4 { moved = max(moved, hypot(old[i].x - q[i].x, old[i].y - q[i].y)) }
            // A big jump is believed only once most of the last few outlines agree with it. Apple's page finder
            // can flip back and forth between two outlines (with and without a spiral binding, say), which made
            // the outline jump about and kept the photo from being taken (user, Dec 22); a real move of the page
            // or phone agrees with itself, and is followed a fraction of a second later.
            if moved >= 0.02 {
                let near = { (r: [CGPoint], d: CGFloat) in (0..<4).allSatisfy { hypot(r[$0].x - q[$0].x, r[$0].y - q[$0].y) < d } }
                let before = Array(recent.dropLast())
                let agreeing = before.filter { near($0, 0.02) }.count
                let moving = before.count >= 2 && before.suffix(2).allSatisfy { near($0, 0.03) }   // a steady move
                if agreeing < 3 && !moving { return }
            }
            // small changes are mostly noise from the detector: follow them gently; real moves quickly
            let a: CGFloat = moved < 0.004 ? 0 : (moved < 0.02 ? 0.3 : 0.7)
            if a > 0 { quad = (0..<4).map { CGPoint(x: old[$0].x + (q[$0].x - old[$0].x) * a, y: old[$0].y + (q[$0].y - old[$0].y) * a) } }
            if moved < 0.015 && phoneStill { steadySince = steadySince ?? now } else { steadySince = nil }
        } else {
            quad = q
            steadySince = nil
        }
        let held = steadySince.map { now.timeIntervalSince($0) } ?? 0
        steady = held > 0.25
        let needed = pageSmall ? Self.smallHoldTime : Self.holdTime
        holdProgress = autoCapture ? min(1, held / needed) : 0
        if autoCapture && held >= needed && now.timeIntervalSince(lastShot) > 3 { capture() }
    }

    func capture() {
        guard state == .running, !capturing else { return }
        capturing = true
        lastShot = Date()
        holdProgress = 0
        let settings: AVCapturePhotoSettings
        if photoOutput.availablePhotoCodecTypes.contains(.hevc) {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            pendingExtension = "heic"
        } else {
            settings = AVCapturePhotoSettings()
            pendingExtension = "jpg"
        }
        if photoOutput.supportedFlashModes.contains(.off) { settings.flashMode = .off }
        settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        settings.photoQualityPrioritization = .quality
        withAnimation(.easeOut(duration: 0.1)) { flash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { withAnimation(.easeIn(duration: 0.25)) { self.flash = false } }
        let angle = photoAngle
        sessionQueue.async {
            if let c = self.photoOutput.connection(with: .video), c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }
}

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard now - lastAnalysis > 0.1, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = now
        let request = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: visionOrientation, options: [:])
        var found: [CGPoint]?
        if (try? handler.perform([request])) != nil, let o = request.results?.first, o.confidence > 0.5 {
            // Vision measures from the bottom left; the screen from the top left
            let pts = [o.topLeft, o.topRight, o.bottomRight, o.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
            let area = Engine.polygonArea(pts)
            if area > 0.12 && area < 0.98 { found = pts }
        }
        DispatchQueue.main.async { self.update(found) }
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        DispatchQueue.main.async {
            self.capturing = false
            if let data = data { self.onPhoto?(data, self.pendingExtension) }
        }
    }
}

/// The live camera picture.
final class PreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var angle: CGFloat = 90 { didSet { applyAngle() } }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyAngle()
    }

    private func applyAngle() {
        if let c = previewLayer.connection, c.isVideoRotationAngleSupported(angle), c.videoRotationAngle != angle {
            c.videoRotationAngle = angle
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let angle: CGFloat

    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        v.backgroundColor = .black
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspect
        v.angle = angle
        return v
    }

    func updateUIView(_ v: PreviewUIView, context: Context) { v.angle = angle }
}

/// The camera screen: the live picture with the page outline, the level, and the shutter.
struct CameraScreen: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraController()
    @State private var showTips = false
    @State private var checking: PageCheck?

    private static let yellow = Color(red: 1, green: 0.84, blue: 0.04)
    private static let green = Color(red: 0.2, green: 0.85, blue: 0.35)

    /// The page is found, held still, and (when shooting down at a table) the phone is level: ready to shoot.
    private var wellPlaced: Bool { camera.quad != nil && camera.steady && (!camera.nearlyFlat || camera.level) }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                viewfinder(in: CGSize(width: geo.size.width, height: max(100, geo.size.height - 190)))
                Spacer(minLength: 8)
                bottomBar
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear {
            camera.autoCapture = model.autoCapture
            camera.onPhoto = { data, ext in
                // before anything else, show where the page's edges were found (Dec 22)
                if let id = model.addPhoto(data: data, fileExtension: ext) {
                    camera.stop()
                    checking = PageCheck(id: id, fromCamera: true)
                }
            }
            camera.setInterfaceOrientation(currentOrientation())
            camera.start()
        }
        .onDisappear { camera.stop() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { camera.setInterfaceOrientation(currentOrientation()) }
        }
        .sheet(isPresented: $showTips) { tips }
        .fullScreenCover(item: $checking) { check in
            PageCheckView(check: check) { accepted in
                checking = nil
                if accepted {
                    dismiss()
                } else {
                    camera.start()          // retake
                }
            }
            .environmentObject(model)
        }
    }

    private func currentOrientation() -> UIInterfaceOrientation {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.effectiveGeometry.interfaceOrientation ?? .portrait
    }

    // MARK: parts

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .semibold))
                    .rotationEffect(.degrees(camera.uiRotation))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(.white.opacity(0.16)))
            }
            .accessibilityLabel("Close camera")
            Spacer()
            Button {
                model.autoCapture.toggle()
                camera.autoCapture = model.autoCapture
            } label: {
                Text("AUTO")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(model.autoCapture ? .black : .white)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Capsule().fill(model.autoCapture ? Self.yellow : .white.opacity(0.16)))
                    .rotationEffect(.degrees(camera.uiRotation))
            }
            .accessibilityLabel(model.autoCapture ? "Automatic photo is on" : "Automatic photo is off")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    @ViewBuilder private var prompt: some View {
        let found = camera.quad != nil
        if camera.state == .running || camera.state == .starting {
            HStack(spacing: 6) {
                if found { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(Color(red: 0.42, green: 0.92, blue: 0.54)) }
                Text(hint)
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(.black.opacity(0.55)))
            .frame(maxWidth: camera.uiRotation == 0 ? nil : 300)
            .fixedSize(horizontal: false, vertical: true)
            .rotationEffect(.degrees(camera.uiRotation))
            .padding(.horizontal, 24)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.2), value: hint)
        }
    }

    private func viewfinder(in space: CGSize) -> some View {
        let aspect = camera.portrait ? CGSize(width: 3, height: 4) : CGSize(width: 4, height: 3)
        let rect = fitRect(aspect, in: space, inset: 0)
        return ZStack {
            switch camera.state {
            case .denied:
                message("Clean Page needs the camera to photograph your pages.", button: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            case .unavailable:
                message("There is no camera here.", button: "Choose from Library") { openLibrary() }
            default:
                CameraPreview(session: camera.session, angle: camera.previewAngle)
                outline
                if camera.nearlyFlat { levelIndicator }
                // the guidance sits in the middle, where the eye is while aiming
                // (below it as the words read, whichever way the phone is turned)
                prompt.offset(x: camera.nearlyFlat ? -70 * sin(camera.uiRotation * .pi / 180) : 0,
                              y: camera.nearlyFlat ? 70 * cos(camera.uiRotation * .pi / 180) : 0)
                if camera.flash { Color.white }
            }
        }
        .frame(width: rect.width, height: rect.height)
        .clipped()
        .frame(maxWidth: .infinity)
    }

    private var outline: some View {
        SmoothOutline(target: camera.quad, color: wellPlaced ? Self.green : Self.yellow)
    }

    /// A dot that rolls toward the low side; centred when the phone is flat above the page.
    private var levelIndicator: some View {
        let r: CGFloat = 26
        let dx = min(max(camera.tilt.x * 220, -r), r), dy = min(max(camera.tilt.y * 220, -r), r)
        return ZStack {
            Circle().stroke(.white.opacity(0.85), lineWidth: 2).frame(width: 2 * r, height: 2 * r)
            Circle().fill(camera.level ? Self.yellow : .white).frame(width: 14, height: 14).offset(x: dx, y: dy)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var bottomBar: some View {
        HStack {
            Button { openLibrary() } label: {
                Group {
                    if let t = model.items.first(where: { !$0.hidden })?.thumbnail {
                        Image(uiImage: t).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo").font(.title3)
                    }
                }
                .frame(width: 52, height: 52)
                .background(Color(white: 0.15))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.7), lineWidth: 2))
                .rotationEffect(.degrees(camera.uiRotation))
            }
            .accessibilityLabel("Choose from Library instead")
            Spacer()
            Button { camera.capture() } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 5).frame(width: 80, height: 80)
                    Circle()
                        .trim(from: 0, to: camera.holdProgress)
                        .stroke(wellPlaced ? Self.green : Self.yellow, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 80, height: 80)
                    Circle().fill(.white).frame(width: 64, height: 64).scaleEffect(camera.capturing ? 0.85 : 1)
                }
            }
            .disabled(camera.state != .running || camera.capturing)
            .accessibilityLabel("Take photo")
            Spacer()
            Button { showTips = true } label: {
                Image(systemName: "lightbulb").font(.title3)
                    .rotationEffect(.degrees(camera.uiRotation))
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(.white.opacity(0.16)))
            }
            .accessibilityLabel("Photo tips")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .padding(.top, 4)
    }

    private var hint: String {
        switch camera.state {
        case .denied, .unavailable: return ""
        case .starting: return "Starting the camera…"
        case .running: break
        }
        guard camera.quad != nil else { return "Fit the whole page in the frame" }
        if camera.nearlyFlat && !camera.level { return "Tilt until the dot is centered" }
        if camera.pageSmall { return "Move closer, so the page fills the frame" }
        if model.autoCapture { return camera.steady ? "Hold still…" : "Page found · hold still" }
        return "Page found · tap the button"
    }

    private func message(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            Text(text).multilineTextAlignment(.center).foregroundStyle(.white)
            Button(button, action: action).buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.1))
    }

    private func openLibrary() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.showLibrary = true }
    }

    private var tips: some View {
        NavigationStack {
            List {
                Label("Shoot in soft, even daylight, without flash.", systemImage: "sun.max")
                Label("Hold the phone straight above the page. When the dot sits in the middle of the circle, the phone is level.", systemImage: "camera")
                Label("Bring the phone close, so the page fills most of the frame: the closer it is, the more detail the photo keeps.", systemImage: "arrow.up.left.and.arrow.down.right")
                Label("Turn the phone sideways for a landscape page, as with the Camera app.", systemImage: "rotate.right")
                Label("Fit the whole page in the frame. The yellow outline shows the page Clean Page found; it turns green when the phone is still and level.", systemImage: "viewfinder")
                Label("Lay the page flat on a darker surface, so its edges stand out.", systemImage: "doc")
                Label("With AUTO on, the photo is taken by itself once the page is found and you hold still.", systemImage: "timer")
            }
            .navigationTitle("Photo Tips")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showTips = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Glides the drawn outline toward each new detection at the screen's frame rate, and fades it in and out,
/// so the ten-times-a-second detections look like one smooth movement.
final class OutlineSmoother: NSObject, ObservableObject {
    @Published private(set) var shown: [CGPoint]?
    @Published private(set) var opacity: Double = 0
    private var target: [CGPoint]?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    func setTarget(_ q: [CGPoint]?) {
        target = q
        if let q = q, shown == nil || opacity < 0.05 { shown = q }   // appear where the page is, then fade in
        start()
    }

    private func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        last = CACurrentMediaTime()
    }

    func stop() { link?.invalidate(); link = nil }

    @objc private func step(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = min(max(now - last, 0), 0.1)
        last = now
        let k = 1 - exp(-dt / 0.12)             // reaches the new outline in about a third of a second
        var settled = true
        if let t = target, let s = shown, s.count == 4, t.count == 4 {
            var next = s
            for i in 0..<4 {
                next[i] = CGPoint(x: s[i].x + (t[i].x - s[i].x) * k, y: s[i].y + (t[i].y - s[i].y) * k)
                if abs(t[i].x - next[i].x) + abs(t[i].y - next[i].y) > 0.0005 { settled = false }
            }
            shown = next
        }
        let goal: Double = target == nil ? 0 : 1
        let fade = 1 - exp(-dt / 0.08)
        opacity += (goal - opacity) * fade
        if abs(goal - opacity) > 0.01 { settled = false } else { opacity = goal }
        if settled { stop() }
    }

    deinit { link?.invalidate() }
}

private struct SmoothOutline: View {
    let target: [CGPoint]?
    let color: Color
    @StateObject private var smoother = OutlineSmoother()

    var body: some View {
        Canvas { ctx, size in
            guard let q = smoother.shown, q.count == 4, smoother.opacity > 0.01 else { return }
            ctx.opacity = smoother.opacity
            let pts = q.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            var page = Path()
            page.addLines(pts)
            page.closeSubpath()
            var shade = Path(CGRect(origin: .zero, size: size))
            shade.addPath(page)
            ctx.fill(shade, with: .color(.black.opacity(0.42)), style: FillStyle(eoFill: true))
            ctx.fill(page, with: .color(color.opacity(0.06)))
            ctx.stroke(page, with: .color(color), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            for p in pts {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(color))
            }
        }
        .allowsHitTesting(false)
        .onAppear { smoother.setTarget(target) }
        .onChange(of: target) { _, q in smoother.setTarget(q) }
        .onDisappear { smoother.stop() }
    }
}
