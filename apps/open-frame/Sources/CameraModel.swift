import AVFoundation
import SwiftUI

final class PreviewState: ObservableObject {
    @Published var frame: VideoFrame?
}

@MainActor
final class CameraModel: ObservableObject {
    let live = PreviewState()
    private let capture = Capture()

    @Published private(set) var cameras = Camera.discover()
    @Published private(set) var selectedID = ""
    @Published private(set) var selectedMode = -1
    @Published private(set) var deskFraming: DeskFraming = .ultraWide
    @Published private(set) var active = false
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var reference: VideoFrame?
    @Published private(set) var measured: [Int: Coverage] = [:]
    @Published private(set) var automatic: Set<Int> = []
    @Published private(set) var sampled: [Int: VideoFrame] = [:]
    @Published private(set) var failedModes: [Int] = []
    @Published private(set) var baseline: VideoFrame?
    @Published private(set) var fps = 0.0
    @Published private(set) var current: VideoFrame?

    private var comparisonGeneration = 0
    private var metadataUpdate = 0.0
    private var observers: [NSObjectProtocol] = []

    var camera: Camera? { cameras.first { $0.id == selectedID } }
    var frontCamera: Camera? { cameras.first(where: \.isBuiltIn) ?? cameras.first { !$0.isDesk } }

    private var startupCamera: Camera? {
        cameras.first { $0.isDesk && $0.usesBuiltInTransport && !$0.modes.isEmpty } ??
            cameras.first { $0.isDesk && !$0.modes.isEmpty } ??
            frontCamera ?? cameras.first
    }

    var best: Mode? {
        guard let camera else { return nil }
        // Coverage takes precedence. Resolution and frame rate are absent from ranking.
        return camera.modes.filter { measured[$0.id] != nil }.max {
            let lhs = measured[$0.id]!, rhs = measured[$1.id]!
            if abs(lhs.area - rhs.area) > 0.000001 { return lhs.area < rhs.area }
            return min(lhs.width, lhs.height) < min(rhs.width, rhs.height)
        }
    }

    init() {
        selectedID = startupCamera?.id ?? ""
        selectedMode = camera?.preferredMode?.id ?? -1
        capture.onFrame = { [weak self] frame in
            guard let self else { return }
            self.live.frame = frame
            let time = ProcessInfo.processInfo.systemUptime
            if self.current?.mode != frame.mode || self.current?.cameraID != frame.cameraID ||
                self.current?.centerStage != frame.centerStage || time - self.metadataUpdate > 0.6 {
                self.current = frame
                self.fps = frame.fps
                self.metadataUpdate = time
            }
        }
        capture.onError = { [weak self] in self?.status = $0 }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in Task { @MainActor in self?.refresh() }
            })
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func refresh() {
        cameras = Camera.discover()
        if camera == nil {
            stop()
            changeCamera(startupCamera?.id ?? "")
        }
    }

    func start(preferStartupCamera: Bool = false) async {
        guard !active, !busy else { return }
        refresh()
        if preferStartupCamera, let startupCamera { changeCamera(startupCamera.id) }
        busy = true
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: granted = true
        case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
        default: granted = false
        }
        busy = false
        guard !Task.isCancelled else { return }
        guard granted else {
            status = "Allow camera access for Open Frame in System Settings → Privacy & Security → Camera."
            return
        }
        guard let camera, let mode = camera.modes.first(where: { $0.id == selectedMode }) else {
            status = "No camera with a video format is available."
            return
        }
        active = true
        load(camera, mode, fallBackFromDeskView: preferStartupCamera && camera.isDesk)
    }

    func finishOnQuit() { capture.stop(waitForRestoration: true) }

    func stop() {
        capture.stop()
        active = false
        busy = false
        live.frame = nil
        current = nil
        clearComparison()
        status = ""
    }

    private func clearComparison() {
        comparisonGeneration += 1
        automatic = []
        sampled = [:]
        measured = [:]
        failedModes = []
        baseline = nil
        reference = nil
    }

    func changeCamera(_ id: String) {
        guard id != selectedID, !busy else { return }
        selectedID = id
        let standard = reference
        clearComparison()
        reference = standard
        if let camera, let mode = camera.preferredMode {
            selectedMode = mode.id
            if active { load(camera, mode) }
        } else {
            selectedMode = -1
        }
    }

    func changeMode(_ id: Int) {
        guard let camera, let mode = camera.modes.first(where: { $0.id == id }), !busy else { return }
        selectedMode = id
        if active { load(camera, mode) }
    }

    private func load(_ camera: Camera, _ mode: Mode, fallBackFromDeskView: Bool = false) {
        live.frame = nil
        current = nil
        status = "Switching to format #\(mode.id + 1)…"
        capture.select(camera, mode: mode, deskFraming: camera.isDesk ? deskFraming : nil) { [weak self] result in
            switch result {
            case .success: self?.status = ""
            case .failure(let error):
                guard let self else { return }
                if fallBackFromDeskView, let frontCamera = self.frontCamera, frontCamera.preferredMode != nil {
                    self.changeCamera(frontCamera.id)
                } else {
                    self.status = error.localizedDescription
                }
            }
        }
    }

    func toggleDeskFraming() {
        guard active, !busy, let camera, camera.canSelectDeskFraming,
              let mode = camera.modes.first(where: { $0.id == selectedMode }) else { return }
        deskFraming = (current?.deskFraming ?? deskFraming) == .ultraWide ? .desk : .ultraWide
        load(camera, mode)
    }

    func openAppleDeskView() {
        let launcher = AVCaptureDeskViewApplication()
        let configuration = AVCaptureDeskViewApplication.LaunchConfiguration()
        launcher.present(launchConfiguration: configuration) { [weak self] error in
            if let error { Task { @MainActor in self?.status = error.localizedDescription } }
        }
    }

    func takeReference() {
        guard let frontCamera, let camera, active, !busy else { return }
        busy = true
        status = "Sampling the standard webcam preset…"
        captureStandard(from: frontCamera) { [weak self] result in
            guard let self else { return }
            self.busy = false
            if let mode = camera.modes.first(where: { $0.id == self.selectedMode }) {
                self.load(camera, mode)
            }
            switch result {
            case .success(let frame): self.reference = frame
            case .failure(let error): self.status = error.localizedDescription
            }
        }
    }

    func scan() {
        guard let camera, active, !busy, !camera.isDesk else { return }
        clearComparison()
        busy = true
        status = "Sampling standard framing. Keep the camera and scene still."
        captureStandard(from: camera) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let frame):
                self.baseline = frame
                self.reference = frame
                self.scan(camera, index: 0)
            case .failure(let error):
                self.busy = false
                self.status = error.localizedDescription
            }
        }
    }

    private func captureStandard(from camera: Camera, then completion: @escaping (Result<VideoFrame, Error>) -> Void) {
        capture.select(camera, mode: camera.standard) { [weak self] result in
            if case .failure = result,
               let fallback = camera.modes.first(where: { $0.width == 1280 && $0.height == 720 }),
               fallback.id != camera.standard?.id {
                self?.status = "Retrying standard framing at 720p…"
                self?.capture.select(camera, mode: fallback, firstFrame: completion)
            } else {
                completion(result)
            }
        }
    }

    private func scan(_ camera: Camera, index: Int) {
        guard camera.modes.indices.contains(index) else {
            guard let baseline else { busy = false; return }
            let samples = sampled
            let generation = comparisonGeneration
            status = "Checking which frames align with the standard sample…"
            Task {
                let estimates = await Task.detached(priority: .userInitiated) {
                    samples.compactMapValues {
                        if $0.image === baseline.image { return Coverage(width: 1, height: 1) }
                        return SceneRegistration.estimate(reference: baseline.image, candidate: $0.image)
                    }
                }.value
                guard generation == comparisonGeneration else { return }
                measured = estimates
                automatic = Set(estimates.keys)
                busy = false
                if let mode = best ?? camera.modes.first(where: { $0.id == selectedMode }) {
                    changeMode(mode.id)
                }
            }
            return
        }
        let mode = camera.modes[index]
        if let baseline, baseline.mode.id == mode.id, !baseline.centerStage {
            sampled[mode.id] = baseline
            scan(camera, index: index + 1)
            return
        }
        status = "Sampling format \(index + 1) of \(camera.modes.count). Keep the scene still."
        capture.select(camera, mode: mode) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let frame):
                if frame.centerStage { self.failedModes.append(mode.id) }
                else { self.sampled[mode.id] = frame }
            case .failure: self.failedModes.append(mode.id)
            }
            self.scan(camera, index: index + 1)
        }
    }

    func save(_ coverage: Coverage, for id: Int) {
        guard sampled[id] != nil else { return }
        automatic.remove(id)
        measured[id] = coverage
    }
}
