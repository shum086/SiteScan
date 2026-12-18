import SwiftUI
import RoomPlan

/// Full-screen Apple RoomPlan scanner.
/// Tips card → scan (Apple's live coaching on screen) → Done → Processing → Save.
struct RoomScanView: View {
    var onSave: (CapturedRoom) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = RoomScanController()
    @AppStorage("skipScanTips") private var skipTips = false
    @State private var showTips = true
    @State private var started = Date()

    var body: some View {
        ZStack {
            RoomCaptureRepresentable(controller: controller)
                .ignoresSafeArea()

            VStack {
                if controller.phase == .scanning {
                    HStack(spacing: 8) {
                        TimelineView(.periodic(from: started, by: 1)) { ctx in
                            let s = Int(ctx.date.timeIntervalSince(started))
                            Label(String(format: "%d:%02d", s / 60, s % 60), systemImage: "record.circle.fill")
                                .foregroundStyle(.red).monospacedDigit().bold()
                        }
                        Text("Walk slowly along each wall. Aim at corners, doors and windows.")
                            .font(.caption).lineLimit(2)
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    .padding(.top, 8)
                }
                Spacer()
                bottomBar
                    .padding()
                    .padding(.bottom, 20)
            }

            if showTips && !skipTips {
                ScanTipsCard(dontShowAgain: $skipTips) {
                    showTips = false
                    started = Date()
                    controller.start()
                }
            }
        }
        .onAppear {
            if skipTips { showTips = false; started = Date(); controller.start() }
        }
        .onDisappear { controller.stop() }
    }

    @ViewBuilder private var bottomBar: some View {
        switch controller.phase {
        case .idle:
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.bordered)
                Spacer()
            }
        case .scanning:
            HStack {
                Button("Cancel") { controller.stop(); dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    controller.stop()
                } label: {
                    Label("Done", systemImage: "checkmark").font(.headline).frame(minWidth: 110, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
            }
        case .processing:
            HStack {
                Spacer()
                ProgressView("Building floor plan…")
                    .padding(12)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                Spacer()
            }
        case .done:
            HStack {
                Button("Scan again") { controller.restart(); started = Date() }
                    .buttonStyle(.bordered)
                Spacer()
                if let room = controller.finalRoom {
                    Button {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        onSave(room)
                        dismiss()
                    } label: {
                        Label("Save scan", systemImage: "square.and.arrow.down").font(.headline).frame(minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        case .failed(let message):
            VStack(spacing: 10) {
                Text(message)
                    .foregroundStyle(.white).padding(10)
                    .background(.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Button("Close") { dismiss() }.buttonStyle(.bordered)
                    Spacer()
                    Button("Try again") { controller.restart(); started = Date() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

/// One-screen checklist before scanning. Good habits here make the plan far more accurate.
struct ScanTipsCard: View {
    @Binding var dontShowAgain: Bool
    var onStart: () -> Void

    private let tips: [(String, String)] = [
        ("lightbulb.max", "Turn on all lights. Open curtains."),
        ("door.left.hand.open", "Open doors fully so they are found."),
        ("figure.walk", "Walk slowly. Keep 1–3 m from the walls."),
        ("arrow.triangle.turn.up.right.diamond", "Go round the whole room, end where you started."),
        ("square.dashed", "Aim at every corner, window and door for 1–2 seconds."),
        ("iphone", "Hold the phone upright at chest height."),
    ]

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("Before you scan").font(.title2.bold())
                ForEach(tips, id: \.1) { icon, text in
                    HStack(spacing: 12) {
                        Image(systemName: icon).frame(width: 28).foregroundStyle(.blue)
                        Text(text).font(.subheadline)
                    }
                }
                Toggle("Don't show again", isOn: $dontShowAgain).font(.footnote)
                Button(action: onStart) {
                    Text("Start scan").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding(24)
        }
    }
}

final class RoomScanController: NSObject, ObservableObject, RoomCaptureViewDelegate {
    enum Phase: Equatable { case idle, scanning, processing, done, failed(String) }

    let captureView = RoomCaptureView(frame: .zero)
    @Published var finalRoom: CapturedRoom?
    @Published var phase: Phase = .idle

    override init() {
        super.init()
        captureView.delegate = self
    }

    // RoomCaptureViewDelegate requires NSCoding; not used.
    required init?(coder: NSCoder) { fatalError("not used") }
    func encode(with coder: NSCoder) {}

    func start() {
        guard phase == .idle else { return }
        var config = RoomCaptureSession.Configuration()
        config.isCoachingEnabled = true   // Apple's on-screen "move closer / slow down" hints
        captureView.captureSession.run(configuration: config)
        phase = .scanning
    }

    /// Done pressed: stop the camera, RoomPlan then builds the final model.
    func stop() {
        guard phase == .scanning else { return }
        captureView.captureSession.stop()
        phase = .processing
    }

    func restart() {
        finalRoom = nil
        phase = .idle
        start()
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if let error {
            DispatchQueue.main.async { self.phase = .failed(Self.message(for: error)) }
            return false
        }
        return true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async {
            if let error {
                self.phase = .failed(Self.message(for: error))
            } else if processedResult.walls.isEmpty {
                self.phase = .failed("No walls were found. Turn on the lights and walk slowly along every wall.")
            } else {
                self.finalRoom = processedResult
                self.phase = .done
            }
        }
    }

    private static func message(for error: Error) -> String {
        if let e = error as? RoomCaptureSession.CaptureError {
            switch e {
            case .exceedSceneSizeLimit: return "Room too big for one scan (max about 9 x 9 m). Scan it in two parts."
            case .worldTrackingFailure: return "The phone lost track. Move slower and avoid pointing at plain walls or mirrors only."
            case .deviceNotSupported: return "This iPhone has no LiDAR sensor."
            default: break
            }
        }
        return "Scan failed: \(error.localizedDescription). Please try again."
    }
}

struct RoomCaptureRepresentable: UIViewRepresentable {
    let controller: RoomScanController
    func makeUIView(context: Context) -> RoomCaptureView { controller.captureView }
    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}
