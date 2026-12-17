import SwiftUI
import RoomPlan

/// Full-screen Apple RoomPlan scanner. Walk the room slowly; tap Done; tap Save.
struct RoomScanView: View {
    var onSave: (CapturedRoom) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = RoomScanController()

    var body: some View {
        ZStack(alignment: .bottom) {
            RoomCaptureRepresentable(controller: controller)
                .ignoresSafeArea()

            HStack {
                Button("Cancel") {
                    controller.stop()
                    dismiss()
                }
                .buttonStyle(.bordered)

                Spacer()

                if let room = controller.finalRoom {
                    Button("Save scan") {
                        onSave(room)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                } else if controller.isScanning {
                    Button("Done") { controller.stop() }
                        .buttonStyle(.borderedProminent)
                } else {
                    ProgressView("Processing…")
                        .padding(8)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding()
            .padding(.bottom, 20)
        }
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
    }
}

final class RoomScanController: NSObject, ObservableObject, RoomCaptureViewDelegate {
    let captureView = RoomCaptureView(frame: .zero)
    @Published var finalRoom: CapturedRoom?
    @Published var isScanning = false

    override init() {
        super.init()
        captureView.delegate = self
    }

    // RoomCaptureViewDelegate requires NSCoding; not used.
    required init?(coder: NSCoder) { fatalError("not used") }
    func encode(with coder: NSCoder) {}

    func start() {
        guard !isScanning, finalRoom == nil else { return }
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
        isScanning = true
    }

    func stop() {
        guard isScanning else { return }
        captureView.captureSession.stop()
        isScanning = false
    }

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        true
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async { self.finalRoom = processedResult }
    }
}

struct RoomCaptureRepresentable: UIViewRepresentable {
    let controller: RoomScanController
    func makeUIView(context: Context) -> RoomCaptureView { controller.captureView }
    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}
