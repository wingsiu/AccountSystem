import SwiftUI
import UIKit

/// First screen after WhatsApp share: Match payment (usual) or Train fingerprints.
struct ShareChooserView: View {
  let images: [UIImage]
  var onTrain: () -> Void
  var onMatchDone: (_ openApp: Bool) -> Void
  var onCancel: () -> Void

  @State private var busy = false
  @State private var status = ""

  private let api = APIClient()

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                Image(uiImage: image)
                  .resizable()
                  .scaledToFill()
                  .frame(width: 72, height: 96)
                  .clipped()
                  .cornerRadius(6)
              }
            }
          }
          Text("\(images.count) photo\(images.count == 1 ? "" : "s") from WhatsApp")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Section {
          Button {
            Task { await prepareMatch() }
          } label: {
            Label(
              busy ? "Preparing…" : "Open Payments",
              systemImage: "checkmark.circle.fill"
            )
          }
          .disabled(busy || SharedSettings.token.isEmpty)
          Text("Usual flow: find invoices, pre-check pay date/bank/amount, confirm paid.")
            .font(.caption)
            .foregroundStyle(.secondary)

          Button(action: onTrain) {
            Label("Train fingerprints", systemImage: "person.badge.key.fill")
          }
          .disabled(busy)
          Text("Teach payee names for a student (or co-pay siblings).")
            .font(.caption)
            .foregroundStyle(.secondary)
        } header: {
          Text("What do you want to do?")
        }
        if SharedSettings.token.isEmpty {
          Section {
            Text("Sign in to Ark Admin first, then share again.")
              .foregroundStyle(.red)
          }
        }
        if !status.isEmpty {
          Section { Text(status) }
        }
        Section {
          Button("Cancel", role: .cancel, action: onCancel)
        }
      }
      .navigationTitle("Ark Admin")
      .navigationBarTitleDisplayMode(.inline)
    }
  }

  private func prepareMatch() async {
    busy = true
    status = "OCR…"
    defer { busy = false }
    guard let image = images.first,
          let jpeg = image.jpegData(compressionQuality: 0.85) else {
      status = "Could not read image"
      return
    }
    do {
      let ocr = try await VisionOCR.recognizeText(in: image)
      // Local parse first — works even when NAS still has the old 1,440→440 bug.
      var payee: String?
      var amount = ReceiptAmountParser.extractAmount(from: ocr)
      var payDate: String?
      var bank = 1
      do {
        let parsed = try await api.parsePhoto(ocrText: ocr, imageData: jpeg)
        payee = parsed.payeeName
        amount = ReceiptAmountParser.preferAmount(ocrText: ocr, server: parsed.amount)
        payDate = parsed.payDate
        bank = parsed.bank
        status = "Parsed — opening Match…"
      } catch {
        status = amount != nil
          ? "Opening Match with local amount…"
          : "Parse skipped — opening Match with OCR…"
      }
      SharedSettings.savePendingMatch(
        imageJPEG: jpeg,
        ocrText: ocr,
        payee: payee,
        amount: amount,
        payDate: payDate,
        bank: bank
      )
      onMatchDone(true)
    } catch {
      status = error.localizedDescription
    }
  }
}
