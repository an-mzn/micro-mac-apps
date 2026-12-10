import SwiftUI

struct MeasurementView: View {
    @ObservedObject var model: CameraModel
    @Binding var isPresented: Bool
    @State private var modeID = -1
    @State private var referencePoints: [CGPoint] = []
    @State private var candidatePoints: [CGPoint] = []

    private var candidates: [VideoFrame] {
        model.sampled.values.sorted { $0.mode.id < $1.mode.id }
    }

    private var result: Coverage? {
        Coverage(reference: referencePoints, candidate: candidatePoints)
    }

    private var candidate: VideoFrame? { model.sampled[modeID] }
    private var widest: Int? { model.measured.max { $0.value.width < $1.value.width }?.key }
    private var tallest: Int? { model.measured.max { $0.value.height < $1.value.height }?.key }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Measure Coverage").font(.title2.bold())
            Text("Keep the Mac and lid still and aim at a flat, detailed scene. To check or replace an estimate, click two matching landmarks far apart diagonally in both frames.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
            if candidates.isEmpty {
                Spacer()
                Text(model.status.isEmpty ? "Sample the standard preset and every format in one pass." : model.status)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                HStack {
                    Picker("Sample", selection: $modeID) {
                        ForEach(candidates, id: \.mode.id) { frame in
                            Text("\(frame.mode.title)\(model.measured[frame.mode.id].map { "  ·  \($0.label)\(model.automatic.contains(frame.mode.id) ? " estimated" : "")" } ?? "")")
                                .tag(frame.mode.id)
                        }
                    }
                    Button("Reset Points") { reset() }
                    Spacer()
                    if let best = model.best, let widest, let tallest {
                        Text("Area #\(best.id + 1) · Width #\(widest + 1) · Height #\(tallest + 1)")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 1) {
                    panel("Standard reference", detail: model.baseline?.dimensions ?? "") {
                        FrameView(frame: model.baseline, landmarks: referencePoints) { point in
                            if referencePoints.count == 2 { referencePoints = [] }
                            referencePoints.append(point)
                        }
                    }
                    panel("Format #\(modeID + 1)", detail: candidate?.dimensions ?? "") {
                        FrameView(frame: candidate, landmarks: candidatePoints) { point in
                            if candidatePoints.count == 2 { candidatePoints = [] }
                            candidatePoints.append(point)
                        }
                    }
                }
                .background(.black)
                Text(result.map { "\($0.label) relative to standard framing. Area is the product of both spans." }
                     ?? (referencePoints.count == 2 && candidatePoints.count == 2
                         ? "Choose matching points farther apart on both axes."
                         : "Choose two matching landmarks in each frame."))
                    .font(.callout)
            }
            if model.busy && !candidates.isEmpty {
                Text(model.status).font(.callout).foregroundStyle(.secondary)
            }
            if !model.failedModes.isEmpty {
                Text("No usable settled sample for formats " + model.failedModes.map { "#\($0 + 1)" }.joined(separator: ", ") + ".")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button(candidates.isEmpty ? "Sample All Formats" : "Resample All Formats") {
                    reset()
                    model.scan()
                }
                .disabled(model.busy)
                Spacer()
                Button("Save & Next") {
                    guard let result else { return }
                    model.save(result, for: modeID)
                    if let next = candidates.first(where: { model.measured[$0.mode.id] == nil }) {
                        modeID = next.mode.id
                    } else {
                        reset()
                    }
                }
                .disabled(result == nil || model.busy)
                Button("Done") { isPresented = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 650, height: 470)
        .onChange(of: modeID) { _, _ in reset() }
        .onChange(of: candidates.map(\.mode.id), initial: true) { _, ids in
            if !ids.contains(modeID) { modeID = ids.first ?? -1 }
        }
    }

    private func reset() {
        referencePoints = []
        candidatePoints = []
    }
}
