import SwiftUI
import PDFKit

/// PDF tab: make the report, preview it, save to Files / WhatsApp / email.
struct ReportTabView: View {
    @EnvironmentObject var store: ProjectStore
    @AppStorage("designerName") private var designerName = ""
    @AppStorage("companyName") private var companyName = ""
    @State private var pdfURL: URL?
    @State private var errorText: String?
    @State private var refreshID = UUID()

    var body: some View {
        VStack(spacing: 0) {
            CurrentRoomHeader()
            if let project = store.currentProject {
                VStack(spacing: 12) {
                    Button {
                        do {
                            pdfURL = try ReportBuilder.build(project: project, store: store,
                                                             designer: designerName, company: companyName)
                            refreshID = UUID()
                            errorText = nil
                        } catch {
                            errorText = "Could not make PDF: \(error.localizedDescription)"
                        }
                    } label: {
                        Label(pdfURL == nil ? "Make PDF report" : "Update PDF report", systemImage: "doc.badge.gearshape")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)

                    if let errorText { Text(errorText).foregroundStyle(.red) }

                    if let pdfURL {
                        PDFPreview(url: pdfURL).id(refreshID)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        ShareLink(item: pdfURL) {
                            Label("Save to Files / Send (WhatsApp, email)", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.bordered)
                        Text("Also saved in Files app › On My iPhone › SiteScan › Reports")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Spacer()
                        Image(systemName: "doc.richtext").font(.system(size: 60)).foregroundStyle(.secondary)
                        Text("Report includes: cover, room list, 2D plan in mm, wall & window sizes, tape measurements, notes and photos.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .padding()
                .onChange(of: store.currentProjectID) { pdfURL = nil }
            } else {
                NoSelectionView()
            }
        }
    }
}

struct PDFPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}
