import SwiftUI
import AppKit

@main
struct OpenFrameApp: App {
    var body: some Scene {
        Window("Open Frame", id: "camera") {
            CameraWindow()
                .frame(minWidth: 680, minHeight: 460)
        }
        .defaultSize(width: 980, height: 670)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

struct FrameView: View {
    let frame: VideoFrame?
    var landmarks: [CGPoint] = []
    var mark: ((CGPoint) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            Color(nsColor: .black)
            if let frame {
                let naturalWidth = CGFloat(frame.image.width) * frame.pixelAspect
                let scale = min(geometry.size.width / naturalWidth,
                                geometry.size.height / CGFloat(frame.image.height))
                let width = naturalWidth * scale
                let height = CGFloat(frame.image.height) * scale
                Image(decorative: frame.image, scale: 1)
                    .resizable()
                    .frame(width: width, height: height)
                    .overlay {
                        if let mark {
                            Color.clear.contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { location in
                                    guard width > 0, height > 0 else { return }
                                    mark(CGPoint(x: location.x / width, y: location.y / height))
                                }
                            ForEach(Array(landmarks.enumerated()), id: \.offset) { index, point in
                                Text(String(index + 1))
                                    .font(.caption.bold())
                                    .foregroundStyle(.black)
                                    .frame(width: 20, height: 20)
                                    .background(.yellow, in: Circle())
                                    .position(x: point.x * width, y: point.y * height)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    .accessibilityLabel("Camera frame")
            }
        }
    }
}

struct LiveFeed: View {
    @ObservedObject var state: PreviewState

    var body: some View { FrameView(frame: state.frame) }
}

struct CameraWindow: View {
    @StateObject private var model = CameraModel()
    @State private var compare = false
    @State private var immersive = false
    @State private var showFormats = false
    @State private var showMeasurement = false
    @State private var window: NSWindow?

    var body: some View {
        VStack(spacing: 0) {
            if !immersive { configuration }
            preview
            if !immersive { telemetry }
        }
        .background(WindowReader { candidate in
            if window !== candidate { window = candidate }
        }.frame(width: 0, height: 0))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            if note.object as? NSWindow === window { immersive = false }
        }
        .task { await model.start(preferStartupCamera: true) }
        .onDisappear { model.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.finishOnQuit()
        }
        .sheet(isPresented: $showFormats) { formatSheet }
        .sheet(isPresented: $showMeasurement) {
            MeasurementView(model: model, isPresented: $showMeasurement)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    compare.toggle()
                    if compare && model.active && model.reference == nil { model.takeReference() }
                } label: {
                    Label(compare ? "Single Preview" : "Compare", systemImage: "rectangle.split.2x1")
                }
                .disabled(model.busy)
                Button {
                    guard let window else { return }
                    immersive = !window.styleMask.contains(.fullScreen)
                    window.toggleFullScreen(nil)
                } label: {
                    Label(immersive ? "Exit Full Screen" : "Full-Screen Preview", systemImage: immersive ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .help("Full-Screen Preview")
            }
        }
    }

    private var configuration: some View {
        HStack(spacing: 12) {
            Picker("Camera", selection: Binding(get: { model.selectedID }, set: model.changeCamera)) {
                if model.cameras.isEmpty { Text("No cameras").tag("") }
                ForEach(model.cameras) { camera in Text(camera.name).tag(camera.id) }
            }
            .frame(maxWidth: 290)
            Picker("Format", selection: Binding(get: { model.selectedMode }, set: model.changeMode)) {
                if model.camera?.modes.isEmpty != false { Text("Unavailable").tag(-1) }
                ForEach(model.camera?.modes ?? []) { mode in Text(mode.title).tag(mode.id) }
            }
            .frame(maxWidth: 310)
            Button("Formats") { showFormats = true }
                .disabled(model.cameras.isEmpty)
            Spacer(minLength: 0)
            if model.active {
                Button("Stop Camera", action: model.stop)
            }
        }
        .disabled(model.busy)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var preview: some View {
        ZStack {
            Color.black
            if model.active {
                if compare {
                    HStack(spacing: 1) {
                        panel("Standard reference", detail: model.reference.map { "\($0.dimensions) · \($0.ratio)" } ?? "Sample a standard frame") {
                            FrameView(frame: model.reference)
                        }
                        panel(model.camera?.isDesk == true ? (model.current?.deskFraming == .ultraWide ? "Ultra-Wide · Live" : "Desk View · Live") :
                                model.best?.id == model.selectedMode ? "Best tested · Live" : "Selected format · Live",
                              detail: model.current.map { "\($0.dimensions) · \($0.ratio)" } ?? "") {
                            LiveFeed(state: model.live)
                        }
                    }
                } else {
                    LiveFeed(state: model.live)
                }
                if !model.status.isEmpty {
                    VStack {
                        Spacer()
                        Text(model.status)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .padding(16)
                    .allowsHitTesting(false)
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "video").font(.system(size: 30, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Camera preview").font(.title2.weight(.medium))
                    Button(model.busy ? "Waiting for Camera Access…" : "Start Camera") {
                        Task {
                            await model.start()
                            if compare && model.active { model.takeReference() }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || model.camera == nil)
                    Text(model.status.isEmpty ? "Frames stay on this Mac." : model.status)
                        .font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .environment(\.colorScheme, .dark)
            }
        }
    }

    private var telemetry: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 14) {
                Text(model.camera?.name ?? "No camera").fontWeight(.medium)
                if let frame = model.current {
                    Text(frame.dimensions)
                    Text(frame.ratio)
                    Text(model.fps > 0 ? "\(model.fps.formatted(.number.precision(.fractionLength(1)))) fps" : "— fps")
                    if let zoom = frame.displayZoom {
                        Text("\(Mode.number(zoom))× zoom")
                    }
                    Text(frame.centerStage ? "Center Stage active" : "Center Stage off")
                        .foregroundStyle(frame.centerStage ? Color.orange : .secondary)
                }
                Spacer(minLength: 0)
            }
            .monospacedDigit()
            .font(.callout)
            HStack(spacing: 8) {
                if model.camera?.isDesk == true {
                    Text(model.current?.deskFraming == .ultraWide ? "Ultra-wide camera setup feed" : "Desk View")
                    if model.camera?.canSelectDeskFraming == true {
                        Button(model.current?.deskFraming == .ultraWide ? "Desk Crop" : "Full Ultra-Wide", action: model.toggleDeskFraming)
                            .disabled(!model.active || model.busy)
                    }
                    Button("Apple Setup", action: model.openAppleDeskView)
                        .help("Open Apple’s Desk View setup window")
                    if let frontCamera = model.frontCamera, frontCamera.isBuiltIn {
                        Button("Built-in View") { model.changeCamera(frontCamera.id) }
                            .disabled(model.busy)
                    }
                } else if let best = model.best {
                    Text("#\(best.id + 1) \(model.automatic.contains(best.id) ? "estimated widest by area" : "leads by area") · \(model.measured.count)/\(model.camera?.modes.count ?? 0) assessed")
                    Button("Show Best") { model.changeMode(best.id); compare = true }
                        .disabled(!model.active || model.busy)
                } else {
                    Text(model.camera == nil ? "Connect a camera to begin." : "Coverage unmeasured")
                }
                Spacer(minLength: 0)
                if compare {
                    Button("Sample Standard", action: model.takeReference)
                        .disabled(!model.active || model.busy || model.frontCamera == nil)
                }
                if model.camera?.isDesk == false {
                    Button(model.sampled.isEmpty ? "Measure Coverage…" : "Review Coverage…") { showMeasurement = true }
                        .disabled(!model.active || model.busy)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var formatSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Camera Formats").font(.title2.bold())
            List {
                ForEach(model.cameras) { camera in
                    Section(camera.name) {
                        ForEach(camera.modes) { mode in
                            HStack {
                                Text(mode.title)
                                Spacer()
                                Text(mode.rates.isEmpty ? "Frame rate unavailable" : "\(mode.rates) fps")
                                    .foregroundStyle(.secondary)
                            }
                            .monospacedDigit()
                            .contextMenu {
                                Button("Select This Format") {
                                    model.changeCamera(camera.id)
                                    model.changeMode(mode.id)
                                    showFormats = false
                                }
                                .disabled(model.busy)
                            }
                        }
                    }
                }
            }
            HStack {
                Text(model.cameras.contains(where: \.isDesk) ? "Desk View is available as a separate camera." : "AVFoundation has not published a Desk View camera.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { showFormats = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 630, height: 440)
    }
}

func panel<Content: View>(_ title: String, detail: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 0) {
        HStack {
            Text(title).fontWeight(.medium)
            Spacer()
            Text(detail).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        content()
    }
    .frame(maxWidth: .infinity)
}

struct WindowReader: NSViewRepresentable {
    let receive: (NSWindow) -> Void

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.receive = receive
        return view
    }

    func updateNSView(_ nsView: Reader, context: Context) { nsView.receive = receive }

    final class Reader: NSView {
        var receive: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { DispatchQueue.main.async { [weak self] in self?.receive?(window) } }
        }
    }
}
