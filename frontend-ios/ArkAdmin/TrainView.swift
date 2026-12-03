import PhotosUI
import SwiftUI
import UIKit

struct TrainView: View {
  @EnvironmentObject var session: SessionStore
  @Environment(\.scenePhase) private var scenePhase

  @State private var items: [APIModels.SuggestItem] = []
  @State private var error = ""
  @State private var loading = false
  @State private var selected: APIModels.SuggestItem?
  @State private var progressLabel = ""
  @State private var enough = false
  @State private var pickerItems: [PhotosPickerItem] = []
  @State private var busy = false
  @State private var status = ""
  @State private var dismissedIds = SharedSettings.dismissedTrainStudentIds
  @State private var dismissedNames = SharedSettings.dismissedTrainStudentNames
  @State private var searchText = ""
  @State private var searchHits: [APIModels.StudentHit] = []
  @State private var searching = false
  @State private var confirmReset = false
  @State private var showCamera = false
  @State private var coPayIds = SharedSettings.coPayStudentIds
  @State private var coPayNames = SharedSettings.coPayStudentNames
  @State private var coPaySearch = ""
  @State private var coPayHits: [APIModels.StudentHit] = []

  private var visibleItems: [APIModels.SuggestItem] {
    items.filter { !dismissedIds.contains($0.studentId) }
  }

  private var remainingCount: Int { visibleItems.count }

  private var dismissedList: [(id: Int, name: String)] {
    dismissedIds.sorted().map { id in
      (id, dismissedNames[id] ?? items.first(where: { $0.studentId == id })?.studentName ?? "#\(id)")
    }
  }

  var body: some View {
    NavigationStack {
      List {
        // Primary action first so it’s always visible
        if let selected {
          Section {
            Text("\(selected.studentName) (#\(selected.studentId))")
              .font(.headline)

            // Prominent enough / need-more banner (was easy to miss as plain subtitle)
            HStack(alignment: .top, spacing: 10) {
              Image(systemName: enough ? "checkmark.seal.fill" : "exclamationmark.circle.fill")
                .font(.title2)
                .foregroundStyle(enough ? Color.green : Color.orange)
              VStack(alignment: .leading, spacing: 4) {
                Text(enough ? "Enough fingerprints" : "Need more fingerprints")
                  .font(.headline)
                  .foregroundStyle(enough ? Color.green : Color.orange)
                Text(progressLabel.isEmpty ? selected.progressLabel : progressLabel)
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
                if enough {
                  Text("This student is ready for Match. Tap Done for the next one, or Clear & retrain if photos were wrong.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
              }
            }
            .padding(.vertical, 4)

            if !enough {
              PhotosPicker(
                selection: $pickerItems,
                maxSelectionCount: 10,
                matching: .images
              ) {
                Label(
                  busy ? "Adding fingerprints…" : "Add fingerprint photos",
                  systemImage: "plus.circle.fill"
                )
              }
              .disabled(busy)

              Button {
                showCamera = true
              } label: {
                Label("Take photo with camera", systemImage: "camera.fill")
              }
              .disabled(busy)

              // Co-pay siblings: same parent pays for several students
              DisclosureGroup("Also teach co-pay students (\(coPayIds.filter { $0 != selected.studentId }.count))") {
            Text("Same parent FPS → teach siblings too. After photos, they leave the waiting list (Disabled).")
              .font(.caption2)
              .foregroundStyle(.secondary)
                ForEach(coPayIds.filter { $0 != selected.studentId }, id: \.self) { sid in
                  HStack {
                    Text(coPayNames[sid] ?? "#\(sid)")
                    Spacer()
                    Button("Remove", role: .destructive) {
                      SharedSettings.removeCoPayStudent(sid)
                      reloadCoPay()
                    }
                    .font(.caption)
                  }
                }
                TextField("Find sibling by name", text: $coPaySearch)
                  .textInputAutocapitalization(.never)
                  .onSubmit { Task { await searchCoPay() } }
                Button("Search sibling") { Task { await searchCoPay() } }
                  .disabled(coPaySearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                ForEach(coPayHits.filter { $0.id != selected.studentId }) { hit in
                  Button {
                    SharedSettings.addCoPayStudent(id: hit.id, name: hit.studentName)
                    reloadCoPay()
                    coPayHits = []
                    coPaySearch = ""
                    status = "Will also teach \(hit.studentName) with the same payee photos."
                  } label: {
                    Text("+ \(hit.studentName) (#\(hit.id))")
                  }
                }
                if !coPayIds.isEmpty {
                  Button("Clear co-pay list", role: .destructive) {
                    SharedSettings.clearCoPayStudents()
                    reloadCoPay()
                  }
                }
              }

              Text("Or WhatsApp → multi-select → Share → Ark Admin → Learn all.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if !status.isEmpty {
              Text(status).font(.caption)
            }

            Button("Clear fingerprints & retrain", role: .destructive) {
              confirmReset = true
            }
            .disabled(busy)

            if enough {
              Button("Done — next student") {
                clearCoPayAndSelection()
                Task { await load(showStatus: true) }
              }
            } else {
              Button("Clear selection") { clearCoPayAndSelection() }
              Button("Disable (hide from list)") {
                dismissStudent(selected.studentId, name: selected.studentName)
              }
            }
          } header: {
            Text(enough ? "Enough · \(selected.studentName)" : "Add fingerprint")
          } footer: {
            Text(enough
                 ? "Fingerprints are sufficient for matching."
                 : "Choose payment screenshots that show the payee / FPS name.")
              .font(.caption2)
          }
        } else {
          Section {
            Text("1. Search or tap a student below\n2. Tap Add fingerprint photos")
              .foregroundStyle(.secondary)
          } header: {
            Text("Add fingerprint")
          }
        }

        Section {
          TextField("Find student by name / id", text: $searchText)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit { Task { await runSearch() } }
          Button(searching ? "Searching…" : "Search") {
            Task { await runSearch() }
          }
          .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searching)
          ForEach(searchHits) { hit in
            Button {
              selectStudent(
                id: hit.id,
                name: hit.studentName,
                progress: "Ready to train / retrain",
                isEnough: false
              )
              searchHits = []
              searchText = ""
              status = "Selected \(hit.studentName). Now tap Add fingerprint photos."
              Task { await refreshSelectedProgress() }
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(hit.studentName).font(.headline)
                  if let chi = hit.chiName, !chi.isEmpty {
                    Text(chi).font(.caption).foregroundStyle(.secondary)
                  }
                  Text("#\(hit.id) · tap to add fingerprint")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "plus.circle")
                  .foregroundStyle(.tint)
              }
            }
          }
        } header: {
          Text("Find any student")
        }

        Section {
          if loading { ProgressView("Refreshing…") }
          ForEach(visibleItems) { item in
            Button {
              selectStudent(
                id: item.studentId,
                name: item.studentName,
                progress: item.progressLabel,
                isEnough: item.enough,
                suggestItem: item
              )
              status = "Selected \(item.studentName). Now tap Add fingerprint photos."
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 4) {
                  Text(item.studentName).font(.headline)
                  Text(item.progressLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                  Text(item.reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                  Text("Tap to add fingerprint")
                    .font(.caption2)
                    .foregroundStyle(.tint)
                }
                Spacer()
                Image(systemName: "plus.circle")
                  .foregroundStyle(.tint)
              }
            }
            .swipeActions(edge: .leading) {
              Button {
                selectStudent(
                  id: item.studentId,
                  name: item.studentName,
                  progress: item.progressLabel,
                  isEnough: item.enough,
                  suggestItem: item
                )
                status = "Selected \(item.studentName). Now tap Add fingerprint photos."
              } label: {
                Label("Add", systemImage: "plus")
              }
              .tint(.blue)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
              Button("Disable", role: .destructive) {
                dismissStudent(item.studentId, name: item.studentName)
              }
            }
          }
          if visibleItems.isEmpty && !loading && error.isEmpty {
            Text(items.isEmpty
                   ? "No students in Suggested. Search above, then Add fingerprint photos."
                   : "All suggestions are disabled — re-enable below.")
              .foregroundStyle(.secondary)
          }
        } header: {
          Text("Suggested · \(remainingCount) remaining")
        } footer: {
          Text("After co-pay teach, siblings leave this list (see Disabled → Re-enable if you want more photos).")
            .font(.caption2)
        }

        if !dismissedList.isEmpty {
          Section {
            ForEach(dismissedList, id: \.id) { row in
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(row.name)
                  Text("#\(row.id)").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Re-enable") {
                  SharedSettings.undismissTrainStudent(row.id)
                  dismissedIds = SharedSettings.dismissedTrainStudentIds
                  dismissedNames = SharedSettings.dismissedTrainStudentNames
                }
              }
            }
            Button("Re-enable all", role: .destructive) {
              SharedSettings.clearDismissedTrainStudents()
              dismissedIds = []
              dismissedNames = [:]
            }
          } header: {
            Text("Disabled · \(dismissedList.count)")
          }
        }

        if !error.isEmpty {
          Section { Text(error).foregroundStyle(.red) }
        }
      }
      .navigationTitle("Train · \(remainingCount) left")
      .navigationBarTitleDisplayMode(.large)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Refresh") {
            Task { await load(showStatus: true) }
          }
          .disabled(loading || busy)
        }
      }
      .onChange(of: pickerItems) { newItems in
        guard !newItems.isEmpty else { return }
        Task { await learnFromPicker(newItems) }
      }
      .confirmationDialog(
        "Clear all learned payee photos for this student and start over?",
        isPresented: $confirmReset,
        titleVisibility: .visible
      ) {
        Button("Clear & retrain", role: .destructive) {
          Task { await resetSelected() }
        }
        Button("Cancel", role: .cancel) {}
      }
      .sheet(isPresented: $showCamera) {
        CameraPicker { image in
          showCamera = false
          guard let image else { return }
          Task { await learnFromCamera(image) }
        }
        .ignoresSafeArea()
      }
      .task { await load(showStatus: false) }
      .onAppear {
        restorePendingSelection()
        reloadCoPay()
      }
      .onReceive(NotificationCenter.default.publisher(for: .arkAdminOpenTrain)) { _ in
        restorePendingSelection()
        Task { await load(showStatus: true) }
      }
      .onChange(of: scenePhase) { phase in
        if phase == .active {
          restorePendingSelection()
          Task { await load(showStatus: false) }
        }
      }
    }
  }

  private func reloadCoPay() {
    coPayIds = SharedSettings.coPayStudentIds
    coPayNames = SharedSettings.coPayStudentNames
  }

  private func alsoStudentIds(for primary: Int) -> [Int] {
    SharedSettings.coPayStudentIds.filter { $0 != primary }
  }

  /// After co-pay teach, hide siblings from Suggested (one payee is enough for Match; they otherwise stay “need more”).
  private func removeCoPayFromWaitingList(primaryId: Int) {
    let extras = alsoStudentIds(for: primaryId)
    guard !extras.isEmpty else { return }
    for sid in extras {
      let name = SharedSettings.coPayStudentNames[sid]
        ?? items.first(where: { $0.studentId == sid })?.studentName
        ?? "#\(sid)"
      SharedSettings.dismissTrainStudent(sid, name: name)
    }
    dismissedIds = SharedSettings.dismissedTrainStudentIds
    dismissedNames = SharedSettings.dismissedTrainStudentNames
    // Drop them from the in-memory suggest list too so UI updates immediately.
    items.removeAll { extras.contains($0.studentId) }
  }

  private func searchCoPay() async {
    do {
      coPayHits = try await session.api.searchStudents(query: coPaySearch)
    } catch {
      status = error.localizedDescription
    }
  }

  private func selectStudent(
    id: Int,
    name: String,
    progress: String,
    isEnough: Bool,
    suggestItem: APIModels.SuggestItem? = nil
  ) {
    if let suggestItem {
      selected = suggestItem
    } else {
      selected = APIModels.SuggestItem(
        studentId: id,
        studentName: name,
        reason: "manual / search",
        progressLabel: progress
      )
    }
    progressLabel = progress
    enough = isEnough || progress.lowercased().hasPrefix("enough")
    SharedSettings.pendingTrainStudentId = id
    SharedSettings.pendingTrainStudentName = name
    SharedSettings.flush()
    SharedSettings.undismissTrainStudent(id)
    dismissedIds = SharedSettings.dismissedTrainStudentIds
    dismissedNames = SharedSettings.dismissedTrainStudentNames
  }

  private func restorePendingSelection() {
    dismissedIds = SharedSettings.dismissedTrainStudentIds
    dismissedNames = SharedSettings.dismissedTrainStudentNames
    guard let sid = SharedSettings.pendingTrainStudentId else { return }
    let name = SharedSettings.pendingTrainStudentName

    if let item = visibleItems.first(where: { $0.studentId == sid }) {
      selectStudent(
        id: item.studentId,
        name: item.studentName,
        progress: item.progressLabel,
        isEnough: item.enough,
        suggestItem: item
      )
    } else if selected?.studentId != sid {
      selectStudent(
        id: sid,
        name: name.isEmpty ? "#\(sid)" : name,
        progress: SharedSettings.lastLearnStudentId == sid
          ? SharedSettings.lastLearnProgressLabel
          : "Ready to train / retrain",
        isEnough: SharedSettings.lastLearnStudentId == sid && SharedSettings.lastLearnEnough
      )
    }

    applyCachedLearnIfNeeded(for: sid)
  }

  private func applyCachedLearnIfNeeded(for sid: Int) {
    guard SharedSettings.lastLearnStudentId == sid else { return }
    let label = SharedSettings.lastLearnProgressLabel
    guard !label.isEmpty else { return }
    progressLabel = label
    enough = SharedSettings.lastLearnEnough || label.lowercased().hasPrefix("enough")
    if enough {
      status = "Enough fingerprints ✓"
    } else if status.isEmpty || status.contains("Selected") || status.contains("Refreshing") {
      status = "Last share: \(label)"
    }
  }

  private func markProgress(label: String, isEnough: Bool, payeeNameCount: Int = 0, tokenCount: Int = 0, sampleCount: Int = 0) {
    progressLabel = label
    enough = isEnough
      || label.lowercased().hasPrefix("enough")
      || APIModels.SuggestItem.inferredEnough(
        payeeNameCount: payeeNameCount,
        tokenCount: tokenCount,
        sampleCount: sampleCount
      )
    if enough && !progressLabel.lowercased().contains("enough") {
      progressLabel = "Enough fingerprints · \(progressLabel)"
    }
  }

  private func dismissStudent(_ id: Int, name: String) {
    SharedSettings.dismissTrainStudent(id, name: name)
    dismissedIds = SharedSettings.dismissedTrainStudentIds
    dismissedNames = SharedSettings.dismissedTrainStudentNames
    if selected?.studentId == id {
      clearCoPayAndSelection()
    }
  }

  private func clearCoPayAndSelection() {
    SharedSettings.clearCoPayStudents()
    reloadCoPay()
    clearSelection()
  }

  private func clearSelection() {
    selected = nil
    enough = false
    progressLabel = ""
    status = ""
    SharedSettings.pendingTrainStudentId = nil
    SharedSettings.pendingTrainStudentName = ""
    SharedSettings.flush()
  }

  private func runSearch() async {
    searching = true
    error = ""
    defer { searching = false }
    do {
      searchHits = try await session.api.searchStudents(query: searchText)
      if searchHits.isEmpty {
        status = "No students matched “\(searchText)”."
      } else {
        status = "Found \(searchHits.count). Tap one, then Add fingerprint photos."
      }
    } catch {
      self.error = error.localizedDescription
      status = "Search failed: \(error.localizedDescription)"
    }
  }

  private func resetSelected() async {
    guard let student = selected else { return }
    busy = true
    defer { busy = false }
    do {
      let res = try await session.api.resetFingerprint(studentId: student.studentId)
      enough = false
      progressLabel = res.progressLabel
      status = "Cleared. Tap Add fingerprint photos."
      SharedSettings.saveLastLearn(
        studentId: student.studentId,
        label: res.progressLabel,
        enough: false,
        sampleCount: 0
      )
      SharedSettings.undismissTrainStudent(student.studentId)
      dismissedIds = SharedSettings.dismissedTrainStudentIds
      await load(showStatus: false)
      selectStudent(
        id: student.studentId,
        name: student.studentName,
        progress: res.progressLabel,
        isEnough: false
      )
    } catch {
      status = error.localizedDescription
        + " (Redeploy backend for Clear & retrain, or keep adding correct photos.)"
    }
  }

  private func load(showStatus: Bool) async {
    loading = true
    error = ""
    if showStatus { status = "Refreshing…" }
    defer { loading = false }
    dismissedIds = SharedSettings.dismissedTrainStudentIds
    dismissedNames = SharedSettings.dismissedTrainStudentNames
    restorePendingSelection()

    do {
      items = try await session.api.suggestFingerprints()
      let sid = selected?.studentId ?? SharedSettings.pendingTrainStudentId
      if let sid {
        if let updated = items.first(where: { $0.studentId == sid }) {
          selected = updated
          progressLabel = updated.progressLabel
          enough = updated.enough || APIModels.SuggestItem.inferredEnough(
            payeeNameCount: updated.payeeNameCount,
            tokenCount: updated.tokenCount,
            sampleCount: updated.sampleCount
          )
          if enough && !progressLabel.lowercased().contains("enough") {
            progressLabel = "Enough (\(updated.payeeNameCount) payees, \(updated.sampleCount) photos)"
          }
          if showStatus {
            status = enough
              ? "Enough fingerprints · \(updated.studentName)"
              : "Updated · \(updated.studentName): \(updated.progressLabel)"
          }
        } else if selected != nil {
          // Not in Suggested (search pick, or finished training). Pull live progress.
          await refreshSelectedProgress()
          if showStatus {
            let name = selected?.studentName ?? SharedSettings.pendingTrainStudentName ?? ""
            status = enough
              ? "Enough fingerprints · \(name)"
              : "Refreshed · \(name): \(progressLabel.isEmpty ? "Need more fingerprints" : progressLabel)"
          }
        }
      } else if showStatus {
        status = "Refreshed · \(visibleItems.count) suggested"
      }
      applyCachedLearnIfNeeded(for: sid ?? -1)
    } catch {
      self.error = error.localizedDescription
      if showStatus { status = "Refresh failed: \(error.localizedDescription)" }
      if let sid = SharedSettings.pendingTrainStudentId {
        applyCachedLearnIfNeeded(for: sid)
      }
    }
  }

  private func refreshSelectedProgress() async {
    guard let sid = selected?.studentId ?? SharedSettings.pendingTrainStudentId else { return }
    do {
      let res = try await session.api.fingerprintProgress(studentId: sid)
      markProgress(
        label: res.progressLabel,
        isEnough: res.enough,
        payeeNameCount: res.payeeNameCount,
        tokenCount: res.tokenCount,
        sampleCount: res.sampleCount
      )
      SharedSettings.saveLastLearn(
        studentId: sid,
        label: progressLabel,
        enough: enough,
        sampleCount: res.sampleCount
      )
      if selected == nil {
        selectStudent(
          id: sid,
          name: SharedSettings.pendingTrainStudentName,
          progress: res.progressLabel,
          isEnough: res.enough
        )
      }
    } catch {
      applyCachedLearnIfNeeded(for: sid)
    }
  }

  private func learnFromCamera(_ image: UIImage) async {
    guard let student = selected else { return }
    busy = true
    defer { busy = false }
    status = "Learning from camera…"
    do {
      let ocr = try await VisionOCR.recognizeText(in: image)
      let data = image.jpegData(compressionQuality: 0.85)
      var payee: String?
      var bankRef: String?
      if let data {
        do {
          let parsed = try await session.api.parsePhoto(ocrText: ocr, imageData: data)
          payee = parsed.payeeName
          bankRef = parsed.bankRef
        } catch {}
      }
      let coPay = alsoStudentIds(for: student.studentId)
      let res = try await session.api.learn(
        studentId: student.studentId,
        payeeName: payee,
        bankRef: bankRef,
        ocrText: ocr,
        alsoStudentIds: coPay
      )
      progressLabel = res.progressLabel
      enough = res.enough || res.progressLabel.lowercased().hasPrefix("enough")
      SharedSettings.saveLastLearn(
        studentId: student.studentId,
        label: res.progressLabel,
        enough: enough,
        sampleCount: res.sampleCount
      )
      removeCoPayFromWaitingList(primaryId: student.studentId)
      if !coPay.isEmpty {
        status = "Taught co-pay (\(coPay.count) sibling(s)) — removed from waiting list. \(res.progressLabel)"
      } else {
        status = enough
          ? "Enough fingerprints ✓"
          : "Saved camera photo. \(res.progressLabel)"
      }
      await load(showStatus: false)
    } catch {
      status = error.localizedDescription
    }
  }

  private func learnFromPicker(_ pickerSelection: [PhotosPickerItem]) async {
    guard let student = selected else { return }
    busy = true
    defer {
      busy = false
      pickerItems = []
    }
    var learned = 0
    for (index, item) in pickerSelection.enumerated() {
      do {
        status = "Photo \(index + 1)/\(pickerSelection.count)…"
        guard let data = try await item.loadTransferable(type: Data.self),
              let img = UIImage(data: data) else { continue }
        let ocr = try await VisionOCR.recognizeText(in: img)
        var payee: String?
        var bankRef: String?
        do {
          let parsed = try await session.api.parsePhoto(ocrText: ocr, imageData: data)
          payee = parsed.payeeName
          bankRef = parsed.bankRef
        } catch {}
        let coPay = alsoStudentIds(for: student.studentId)
        let res = try await session.api.learn(
          studentId: student.studentId,
          payeeName: payee,
          bankRef: bankRef,
          ocrText: ocr,
          alsoStudentIds: coPay
        )
        learned += 1
        progressLabel = res.progressLabel
        enough = res.enough || res.progressLabel.lowercased().hasPrefix("enough")
        SharedSettings.saveLastLearn(
          studentId: student.studentId,
          label: res.progressLabel,
          enough: enough,
          sampleCount: res.sampleCount
        )
        removeCoPayFromWaitingList(primaryId: student.studentId)
        if !coPay.isEmpty {
          status = "Taught co-pay (\(coPay.count) sibling(s)) — removed from waiting list."
        } else {
          status = enough
            ? "Enough fingerprints ✓"
            : "Saved \(learned)/\(pickerSelection.count). \(res.progressLabel)"
        }
        if enough { break }
      } catch {
        status = error.localizedDescription
      }
    }
    if learned > 0 {
      await load(showStatus: true)
    }
  }
}

// MARK: - Camera

struct CameraPicker: UIViewControllerRepresentable {
  var onFinish: (UIImage?) -> Void

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
    picker.delegate = context.coordinator
    picker.allowsEditing = false
    return picker
  }

  func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let onFinish: (UIImage?) -> Void
    init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
      onFinish(nil)
    }

    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      onFinish(info[.originalImage] as? UIImage)
    }
  }
}
