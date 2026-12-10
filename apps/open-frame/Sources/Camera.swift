import AVFoundation
import AppKit
import CoreImage

struct Mode: Identifiable, Hashable {
    let id: Int
    let format: AVCaptureDevice.Format
    let width: Int
    let height: Int
    let code: String
    let rates: String

    init(_ id: Int, _ format: AVCaptureDevice.Format) {
        self.id = id
        self.format = format
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        width = Int(dimensions.width)
        height = Int(dimensions.height)
        let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription).bigEndian
        code = withUnsafeBytes(of: subtype) { String(bytes: $0, encoding: .ascii) } ?? "Video"
        rates = format.videoSupportedFrameRateRanges.map {
            let low = Self.number($0.minFrameRate), high = Self.number($0.maxFrameRate)
            return low == high ? high : "\(low)–\(high)"
        }.joined(separator: ", ")
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    static func ratio(_ width: Int, _ height: Int) -> String {
        var a = width, b = height
        while b != 0 { (a, b) = (b, a % b) }
        return a > 0 ? "\(width / a):\(height / a)" : "—"
    }

    var title: String { "\(width) × \(height)  ·  \(Self.ratio(width, height))  ·  \(code)  ·  #\(id + 1)" }
}

struct Camera: Identifiable {
    // Apple's setup mode exposes the ultra-wide image before desk reprojection.
    static let ultraWideSetupMode = 2
    let device: AVCaptureDevice
    let modes: [Mode]
    var id: String { device.uniqueID }
    var isDesk: Bool { device.deviceType == .deskViewCamera }
    var usesBuiltInTransport: Bool { device.transportType == 0x626c746e }
    var isBuiltIn: Bool { usesBuiltInTransport && !isDesk }
    var name: String { isDesk ? "Built-in Ultra-Wide" : device.localizedName }
    var supportsUltraWideSetup: Bool {
        isDesk && usesBuiltInTransport && OFSupportsDeskViewMode(device, Self.ultraWideSetupMode)
    }

    var standard: Mode? {
        modes.first { $0.width == 1920 && $0.height == 1080 } ??
            modes.first { $0.width == 1280 && $0.height == 720 }
    }

    var preferredMode: Mode? {
        // This format family was measured on the MacBook Pro 12 MP Center Stage camera.
        if isBuiltIn,
           modes.contains(where: { $0.width == 1760 && $0.height == 1328 }),
           modes.contains(where: { $0.width == 1328 && $0.height == 1760 }),
           let square = modes.first(where: { $0.width == 1552 && $0.height == 1552 }) {
            return square
        }
        return provisional
    }

    private var provisional: Mode? {
        // Near-square landscape is a starting point with no coverage evidence.
        modes.min {
            let first = abs(log(Double($0.width) / Double($0.height) / (4.0 / 3)))
            let second = abs(log(Double($1.width) / Double($1.height) / (4.0 / 3)))
            if abs(first - second) < 0.02 { return $0.width * $0.height > $1.width * $1.height }
            return first < second
        }
    }

    init(_ device: AVCaptureDevice) {
        self.device = device
        modes = device.formats.enumerated().compactMap { index, format in
            guard format.mediaType == .video else { return nil }
            return Mode(index, format)
        }
    }

    static func discover() -> [Camera] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
            mediaType: .video, position: .unspecified
        ).devices.map(Camera.init).filter { !$0.isDesk || $0.supportsUltraWideSetup }.sorted {
            if $0.isBuiltIn != $1.isBuiltIn { return $0.isBuiltIn }
            if $0.isDesk != $1.isDesk { return !$0.isDesk }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

struct VideoFrame {
    let image: CGImage
    let mode: Mode
    let pixelAspect: CGFloat
    let cameraID: String
    let fps: Double
    let centerStage: Bool
    let displayZoom: Double?
    var dimensions: String { "\(image.width) × \(image.height)" }
    var ratio: String { Mode.ratio(image.width, image.height) }
}

enum CameraError: LocalizedError {
    case input, output, format(String)
    var errorDescription: String? {
        switch self {
        case .input: "AVFoundation could not open this camera."
        case .output: "AVFoundation could not attach a video output."
        case .format(let detail): "No settled frame for this format. \(detail)"
        }
    }
}

final class Capture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "open-frame.capture", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let context = CIContext()
    private var input: AVCaptureDeviceInput?
    private var requested: Mode?
    private var savedDeskMode: Int?
    private var appliedDeskMode: Int?
    private var savedZoom: Double?
    private var appliedZoom: Double?
    private var generation = 0
    private var settled = 0.0
    private var retries = 0
    private var lastDelivery = "No video sample arrived."
    private var stamp = Double.nan
    private var fps = 0.0
    private var pending: ((Result<VideoFrame, Error>) -> Void)?
    private var generationForUI = 0
    private var events: [NSObjectProtocol] = []
    var onError: ((String) -> Void)?
    var onFrame: ((VideoFrame) -> Void)?
    var onUltraWideUnavailable: (() -> Void)?
    private let delivery = DispatchSemaphore(value: 1)

    override init() {
        super.init()
        output.videoSettings = [:]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        events.append(NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            self?.onError?(error?.localizedDescription ?? "The camera session stopped.")
        })
    }

    deinit {
        events.forEach(NotificationCenter.default.removeObserver)
    }

    func select(_ camera: Camera, mode: Mode?, firstFrame: @escaping (Result<VideoFrame, Error>) -> Void) {
        generationForUI += 1
        let token = generationForUI
        queue.async {
            self.generation = token
            self.pending = firstFrame
            self.requested = mode
            do {
                try self.configure(camera.device, mode: mode)
                if !self.session.isRunning { self.session.startRunning() }
                self.configureFraming(camera.device)
                self.settled = ProcessInfo.processInfo.systemUptime + 0.65
                self.retries = 0
                self.lastDelivery = "No video sample arrived."
                self.stamp = .nan
                self.fps = 0
                self.queue.asyncAfter(deadline: .now() + 7) {
                    guard self.generation == token, self.pending != nil else { return }
                    self.finish(.failure(CameraError.format(self.lastDelivery)))
                    self.requested = nil
                    self.restoreFraming()
                    if self.session.isRunning { self.session.stopRunning() }
                }
            } catch {
                self.finish(.failure(error))
            }
        }
    }

    private func configure(_ device: AVCaptureDevice, mode: Mode?, replaceInput: Bool = false) throws {
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false
        if input?.device.uniqueID != device.uniqueID { restoreFraming() }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if replaceInput || input?.device.uniqueID != device.uniqueID {
            let newInput = try AVCaptureDeviceInput(device: device)
            let previous = input
            if let previous { session.removeInput(previous) }
            guard session.canAddInput(newInput) else {
                if let previous, session.canAddInput(previous) { session.addInput(previous) }
                throw CameraError.input
            }
            session.addInput(newInput)
            input = newInput
        }
        if !session.outputs.contains(output) {
            guard session.canAddOutput(output) else { throw CameraError.output }
            session.addOutput(output)
        }

        if let mode {
            applyMatchingPreset(for: mode)
            try applyFormat(mode, to: device)
        } else if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        } else if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        }

        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func applyMatchingPreset(for mode: Mode) {
        let preset: AVCaptureSession.Preset
        switch (mode.width, mode.height) {
        case (1920, 1080): preset = .hd1920x1080
        case (1280, 720): preset = .hd1280x720
        case (640, 480): preset = .vga640x480
        default: return
        }
        if session.canSetSessionPreset(preset) { session.sessionPreset = preset }
    }

    private func applyFormat(_ mode: Mode, to device: AVCaptureDevice) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = mode.format
    }

    private func configureFraming(_ device: AVCaptureDevice) {
        if device.deviceType == .deskViewCamera {
            let mode = Camera.ultraWideSetupMode
            let previous = OFDeskViewMode(device)
            if previous >= 0, previous != mode, OFSetDeskViewMode(device, mode) {
                if appliedDeskMode != previous { savedDeskMode = previous }
                appliedDeskMode = mode
            }
            let previousZoom = OFDeskViewZoom(device)
            if previousZoom.isFinite, previousZoom > 1.01, OFSetDeskViewZoom(device, 1) {
                if appliedZoom != previousZoom { savedZoom = previousZoom }
                appliedZoom = 1
            }
        } else if device.transportType == 0x626c746e {
            let previous = OFCameraZoom(device)
            let minimum = OFMinimumCameraZoom(device)
            guard previous.isFinite, minimum.isFinite, previous > minimum + 0.01,
                  OFSetCameraZoom(device, minimum) else { return }
            if appliedZoom != previous { savedZoom = previous }
            appliedZoom = minimum
        }
    }

    private func restoreFraming() {
        if let device = input?.device, device.isConnected {
            if let savedDeskMode, OFDeskViewMode(device) == appliedDeskMode {
                _ = OFSetDeskViewMode(device, savedDeskMode)
            }
            if let savedZoom, let appliedZoom {
                if device.deviceType == .deskViewCamera {
                    if abs(OFDeskViewZoom(device) - appliedZoom) < 0.01 {
                        _ = OFSetDeskViewZoom(device, savedZoom)
                    }
                } else if abs(OFCameraZoom(device) - appliedZoom) < 0.01 {
                    _ = OFSetCameraZoom(device, savedZoom)
                }
            }
        }
        savedDeskMode = nil
        appliedDeskMode = nil
        savedZoom = nil
        appliedZoom = nil
    }

    func stop(waitForRestoration: Bool = false) {
        generationForUI += 1
        let token = generationForUI
        queue.async {
            self.generation = token
            self.pending = nil
            self.requested = nil
            self.restoreFraming()
            if self.session.isRunning { self.session.stopRunning() }
        }
        if waitForRestoration { queue.sync {} }
    }

    private func finish(_ result: Result<VideoFrame, Error>) {
        let callback = pending
        pending = nil
        let token = generation
        DispatchQueue.main.async {
            guard token == self.generationForUI else { return }
            callback?(result)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard ProcessInfo.processInfo.systemUptime >= settled,
              let device = input?.device,
              let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        if device.deviceType == .deskViewCamera && OFDeskViewMode(device) != Camera.ultraWideSetupMode {
            let message = "The full ultra-wide feed is unavailable."
            if pending != nil {
                finish(.failure(CameraError.format(message)))
            } else {
                let token = generation
                DispatchQueue.main.async {
                    guard token == self.generationForUI else { return }
                    self.onUltraWideUnavailable?()
                }
            }
            restoreFraming()
            session.stopRunning()
            return
        }
        let activeFormat = device.activeFormat
        if let requested {
            let size = CMVideoFormatDescriptionGetDimensions(activeFormat.formatDescription)
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            let matches = requested.width == width && requested.height == height
            lastDelivery = "Camera reports \(size.width) × \(size.height); output delivers \(width) × \(height)."
            if !matches {
                // Some drivers renegotiate the default when their stream first starts.
                guard retries < 3 else { return }
                retries += 1
                let restart = retries == 2 && session.isRunning
                if restart { session.stopRunning() }
                do {
                    try configure(device, mode: requested, replaceInput: restart)
                    if restart { session.startRunning() }
                    configureFraming(device)
                    settled = ProcessInfo.processInfo.systemUptime + 1.0
                } catch {
                    finish(.failure(error))
                }
                return
            }
        }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let delta = time - stamp
        if delta > 0, delta < 1 { fps = fps == 0 ? 1 / delta : fps * 0.9 + 0.1 / delta }
        stamp = time
        guard fps > 0, delivery.wait(timeout: .now()) == .success else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let pixels = context.createCGImage(image, from: image.extent) else {
            delivery.signal()
            return
        }
        let index = device.formats.firstIndex(of: activeFormat) ?? 0
        let description = CMSampleBufferGetFormatDescription(sample)
        let display = description.map {
            CMVideoFormatDescriptionGetPresentationDimensions($0, usePixelAspectRatio: true, useCleanAperture: false)
        }
        let pixelAspect: CGFloat
        if let display, display.width > 0, display.height > 0 {
            pixelAspect = (display.width / display.height) / (CGFloat(pixels.width) / CGFloat(pixels.height))
        } else {
            pixelAspect = 1
        }
        let zoom = device.deviceType == .builtInWideAngleCamera && device.transportType == 0x626c746e
            ? OFCameraZoom(device) * device.displayVideoZoomFactorMultiplier : .nan
        let frame = VideoFrame(image: pixels, mode: requested ?? Mode(index, activeFormat),
                               pixelAspect: pixelAspect, cameraID: device.uniqueID,
                               fps: fps, centerStage: device.isCenterStageActive,
                               displayZoom: zoom.isFinite && zoom > 0 ? zoom : nil)
        if pending != nil { finish(.success(frame)) }
        let token = generation
        DispatchQueue.main.async {
            defer { self.delivery.signal() }
            guard token == self.generationForUI else { return }
            self.onFrame?(frame)
        }
    }
}
