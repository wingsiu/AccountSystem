import PDFKit
import SwiftUI
import UIKit

struct PDFPreviewPayload: Identifiable {
  let id = UUID()
  let title: String
  let data: Data
}

struct PDFPreviewSheet: View {
  let payload: PDFPreviewPayload
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      PDFKitRepresentedView(data: payload.data)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(payload.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close") { dismiss() }
          }
          ToolbarItem(placement: .primaryAction) {
            Button {
              PrintHelper.airPrint(pdfData: payload.data, jobName: payload.title)
            } label: {
              Label("Print", systemImage: "printer")
            }
          }
        }
    }
  }
}

private struct PDFKitRepresentedView: UIViewRepresentable {
  let data: Data

  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.displayDirection = .vertical
    view.document = PDFDocument(data: data)
    return view
  }

  func updateUIView(_ uiView: PDFView, context: Context) {
    if uiView.document?.dataRepresentation() != data {
      uiView.document = PDFDocument(data: data)
    }
  }
}

enum PrintHelper {
  @MainActor
  static func airPrint(pdfData: Data, jobName: String) {
    let controller = UIPrintInteractionController.shared
    let info = UIPrintInfo.printInfo()
    info.outputType = .general
    info.jobName = jobName
    info.orientation = .portrait
    controller.printInfo = info
    controller.printingItem = pdfData
    controller.present(animated: true)
  }
}
