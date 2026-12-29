import SwiftUI
import UIKit

struct ShareTrainView: View {
  let images: [UIImage]
  /// Called when user finishes; `true` = open main Ark Admin app.
  var onDone: (_ openApp: Bool) -> Void

  @State private var studentId = SharedSettings.pendingTrainStudentId
  @State private var studentName = SharedSettings.pendingTrainStudentName
  @State private var status = ""
  @State private var progressLabel = ""
  @State private var enough = false
  @State private var busy = false
  @State private var learnedCount = 0
  @State private var failedCount = 0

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
        Section("Student") {
          if let studentId {
            Text("\(studentName) (#\(studentId))")
            if !progressLabel.isEmpty {
              Text(progressLabel)
                .font(.caption)
                .foregroundStyle(enough ? .green : .orange)
            }
          } else {
            Text("Open Ark Admin → Train, search/select a student first, then share again.")
              .foregroundStyle(.orange)
          }
          if SharedSettings.token.isEmpty {
            Text("Not signed in. Open Ark Admin, sign in, select the student, then share again.")
              .foregroundStyle(.red)
              .font(.caption)
          }
        }
        if !status.isEmpty {
          Section { Text(status) }
        }
        Section {
          if enough {
            Text("Enough fingerprints. Done opens Ark Admin.")
              .foregroundStyle(.green)
            Button("Done — open Ark Admin") { onDone(true) }
          } else {
            Button(busy ? "Learning…" : "Learn all \(images.count) photo\(images.count == 1 ? "" : "s")") {
              Task { await learnAll() }
            }
            .disabled(busy || studentId == nil || SharedSettings.token.isEmpty)
            Text("After learn, tap Done to return to Ark Admin Train.")
              .font(.caption)
              .foregroundStyle(.secondary)
            Button("Done — open Ark Admin") { onDone(true) }
              .disabled(busy)
            Button("Close without opening app", role: .cancel) { onDone(false) }
          }
        }
      }
      .navigationTitle("Teach payee")
      .navigationBarTitleDisplayMode(.inline)
    }
  }

  private func learnAll() async {
    guard let studentId else { return }
    busy = true
    learnedCount = 0
    failedCount = 0
    defer { busy = false }

    for (index, image) in images.enumerated() {
      if enough { break }
      status = "Photo \(index + 1)/\(images.count): OCR…"
      do {
        let ocrText = try await VisionOCR.recognizeText(in: image)
        guard !ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          failedCount += 1
          status = "Photo \(index + 1): no text — skipped"
          continue
        }

        var payee: String?
        var bankRef: String?
        let jpeg = image.jpegData(compressionQuality: 0.85)
        do {
          let parsed = try await api.parsePhoto(ocrText: ocrText, imageData: jpeg)
          payee = parsed.payeeName
          bankRef = parsed.bankRef
        } catch {
          status = "Photo \(index + 1): parse unavailable, learning from OCR…"
        }

        status = "Photo \(index + 1)/\(images.count): saving…"
        let res = try await api.learn(
          studentId: studentId,
          payeeName: payee,
          bankRef: bankRef,
          ocrText: ocrText,
          alsoStudentIds: SharedSettings.coPayStudentIds.filter { $0 != studentId }
        )
        learnedCount += 1
        progressLabel = res.progressLabel
        enough = res.enough || res.progressLabel.lowercased().hasPrefix("enough")
          || APIModels.SuggestItem.inferredEnough(
            payeeNameCount: res.payeeNameCount,
            tokenCount: res.tokenCount,
            sampleCount: res.sampleCount
          )
        SharedSettings.saveLastLearn(
          studentId: studentId,
          label: enough && !res.progressLabel.lowercased().hasPrefix("enough")
            ? "Enough (\(res.payeeNameCount) payees, \(res.sampleCount) photos)"
            : res.progressLabel,
          enough: enough,
          sampleCount: max(res.sampleCount, learnedCount)
        )
        // Hide co-pay siblings from Train waiting list (same as main app).
        let extras = SharedSettings.coPayStudentIds.filter { $0 != studentId }
        for sid in extras {
          let name = SharedSettings.coPayStudentNames[sid] ?? "#\(sid)"
          SharedSettings.dismissTrainStudent(sid, name: name)
        }
        status = enough
          ? "Enough fingerprints ✓ Opening Ark Admin when you tap Done."
          : "Saved \(learnedCount)/\(images.count). \(res.progressLabel)"
        if res.progressLabel.contains("taught") || !extras.isEmpty {
          status = "\(res.progressLabel) · co-pay removed from waiting list"
        }
      } catch {
        failedCount += 1
        status = "Photo \(index + 1) failed: \(error.localizedDescription)"
      }
    }

    if !enough {
      var summary = "Done. Learned \(learnedCount) of \(images.count)."
      if failedCount > 0 { summary += " Skipped/failed: \(failedCount)." }
      summary += " Tap Done — open Ark Admin."
      status = summary
    }
  }
}
