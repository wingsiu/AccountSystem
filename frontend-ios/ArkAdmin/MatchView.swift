import PhotosUI
import SwiftUI
import UIKit

struct MatchView: View {
  struct ConfirmedInvoice: Identifiable {
    var id: Int { transactionId }
    let transactionId: Int
    let studentId: Int
    let studentName: String
    let net: Int?
    let payDate: String
    let bank: Int
    let payType: Int
    let minus: Double
    let remarks: String
    let earlyBird: Bool
  }

  struct SuccessResult {
    let updatedCount: Int
    let invoices: [ConfirmedInvoice]
    let photoUploaded: Bool
    let note: String?
  }

  /// One row per selected invoice (deduped by transaction id).
  private struct SelectedInvoiceLine: Identifiable {
    var id: Int { transactionId }
    let transactionId: Int
    let studentId: Int
    let studentName: String
    let net: Int?
    let month: String?
    let classList: String?
    let payStatus: Int
  }

  @EnvironmentObject var session: SessionStore
  @Environment(\.scenePhase) private var scenePhase
  @State private var pickerItem: PhotosPickerItem?
  @State private var image: UIImage?
  @State private var imageData: Data?
  @State private var ocrText = ""
  @State private var parse: APIModels.ParseResult?
  @State private var candidates: [APIModels.MatchCandidate] = []
  @State private var selected = Set<Int>()

  @State private var payee = ""
  @State private var amountText = ""
  @State private var payDate = ""
  @State private var bank = 1
  @State private var payType = 1
  @State private var cheque = ""
  @State private var bankDate = ""
  /// Discount UI lives outside the Form (own state) so Early bird stays snappy.
  @State private var discountDraft = DiscountDraft()
  @State private var discountResetID = 0

  /// Manual path: browse all invoices from GET /payments (not match-photo scores).
  @State private var browsePayments: [APIModels.PaymentRow] = []
  @State private var includePaidBrowse = false
  @State private var invoiceSearch = ""
  @State private var browseLoading = false
  @State private var browseReloadTask: Task<Void, Never>?

  @State private var status = ""
  @State private var busy = false
  @State private var ingestingShare = false
  @State private var success: SuccessResult?
  @State private var pdfPreview: PDFPreviewPayload?
  @State private var pdfBusyId: Int?
  @State private var sharePDFURL: URL?

  private var amountValue: Double? {
    let t = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: ",", with: "")
    guard !t.isEmpty, let v = Double(t) else { return nil }
    return v
  }

  private var selectedInvoiceLines: [SelectedInvoiceLine] {
    let browseById = Dictionary(uniqueKeysWithValues: browsePayments.map { ($0.transactionId, $0) })
    let candById = Dictionary(uniqueKeysWithValues: candidates.map { ($0.transactionId, $0) })
    return selected.sorted().compactMap { tid -> SelectedInvoiceLine? in
      if let p = browseById[tid] {
        return SelectedInvoiceLine(
          transactionId: tid,
          studentId: p.studentId,
          studentName: p.studentName,
          net: p.net,
          month: p.month,
          classList: p.classList,
          payStatus: p.payStatus
        )
      }
      if let c = candById[tid] {
        return SelectedInvoiceLine(
          transactionId: tid,
          studentId: c.studentId,
          studentName: c.studentName,
          net: c.net,
          month: c.month,
          classList: c.classList,
          payStatus: c.payStatus
        )
      }
      return SelectedInvoiceLine(
        transactionId: tid,
        studentId: 0,
        studentName: "Invoice #\(tid)",
        net: nil,
        month: nil,
        classList: nil,
        payStatus: 0
      )
    }
  }

  private var selectedNetSum: Int {
    selectedInvoiceLines.reduce(0) { $0 + ($1.net ?? 0) }
  }

  private var expectedPayAmount: Double {
    let sum = selectedNetSum
    guard !selected.isEmpty, sum > 0 else { return 0 }
    let count = selected.count
    if discountDraft.earlyBird {
      return Double(max(0, sum - 100 * count))
    }
    let minus = Int(discountDraft.minusAmount)
    if minus > 0 {
      return Double(max(0, sum - minus * count))
    }
    return Double(sum)
  }

  private var amountMatchesExpected: Bool {
    guard let amt = amountValue, !selected.isEmpty, expectedPayAmount > 0 else { return false }
    return abs(amt - expectedPayAmount) <= 1.0
  }

  private var paidBlockReason: String? {
    if selected.isEmpty { return "Select at least one invoice" }
    if payDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Pay date is required" }
    guard amountValue != nil else { return "Enter payment amount" }
    guard amountMatchesExpected else {
      return String(format: "Amount must match expected %.2f (selected invoices)", expectedPayAmount)
    }
    return nil
  }

  private var saveBlockReason: String? {
    if selected.isEmpty { return "Select at least one invoice" }
    if payDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Pay date is required" }
    return nil
  }

  private var canMarkPaid: Bool { paidBlockReason == nil && !busy }
  private var canSave: Bool { saveBlockReason == nil && !busy }

  /// Cap rows in Form — hundreds of Toggles freeze the UI on first tap.
  private var browseDisplayRows: [APIModels.PaymentRow] {
    Array(browsePayments.prefix(120))
  }

  private var showingMatchForm: Bool { success == nil }
  private var hasMatchSession: Bool {
    success != nil || parse != nil || !ocrText.isEmpty || image != nil || !candidates.isEmpty
  }

  private func candidateSubtitle(_ c: APIModels.MatchCandidate) -> String {
    let reasons = c.reasons.filter { $0 != "amount early-bird" }
    let reasonPart = reasons.isEmpty ? "" : " · " + reasons.joined(separator: ", ")
    var parts = ["net \(c.net.map(String.init) ?? "—")", "score \(c.score)"]
    if let period = LessonPeriodFormat.label(c.month) { parts.append(period) }
    if let cls = c.classList?.trimmingCharacters(in: .whitespacesAndNewlines), !cls.isEmpty {
      parts.append(cls)
    }
    return parts.joined(separator: " · ") + reasonPart
  }

  private func selectedInvoiceSubtitle(_ line: SelectedInvoiceLine) -> String {
    let status = ["unpaid", "paid", "in bank"][min(max(line.payStatus, 0), 2)]
    var parts = ["net \(line.net.map(String.init) ?? "—")", status]
    if let period = LessonPeriodFormat.label(line.month) { parts.append(period) }
    if let cls = line.classList?.trimmingCharacters(in: .whitespacesAndNewlines), !cls.isEmpty {
      parts.append(cls)
    }
    return parts.joined(separator: " · ")
  }

  private func scheduleBrowseReload() {
    browseReloadTask?.cancel()
    browseReloadTask = Task {
      try? await Task.sleep(nanoseconds: 350_000_000)
      guard !Task.isCancelled else { return }
      await loadBrowseInvoices()
    }
  }

  private func loadBrowseInvoices() async {
    browseLoading = true
    defer { browseLoading = false }
    do {
      let res = try await session.api.listPayments(
        search: invoiceSearch.isEmpty ? nil : invoiceSearch,
        payStatus: includePaidBrowse ? nil : 0
      )
      browsePayments = res.payments
      if payDate.isEmpty, let d = res.defaultPayDate, !d.isEmpty {
        payDate = d
      } else if payDate.isEmpty {
        payDate = Self.todayHK()
      }
    } catch {
      status = error.localizedDescription
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        if let success {
          successSection(success)
        }

        if showingMatchForm {
          matchFormSections
            .task { await loadBrowseInvoices() }
            .onChange(of: invoiceSearch) { _ in
              scheduleBrowseReload()
            }
        }

        if !status.isEmpty, success == nil {
          Section {
            Text(status)
              .foregroundStyle(statusLooksLikeError ? Color.red : Color.primary)
          }
        }
      }
      .navigationTitle("Payments")
      .toolbar {
        if hasMatchSession {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close") {
              resetMatchWorkspace()
            }
          }
        }
      }
      .sheet(item: $pdfPreview) { payload in
        PDFPreviewSheet(payload: payload)
      }
      .sheet(isPresented: Binding(
        get: { sharePDFURL != nil },
        set: { if !$0 { sharePDFURL = nil } }
      )) {
        if let url = sharePDFURL {
          ShareSheet(items: [url])
        }
      }
      .task { await ingestPendingShareIfNeeded() }
      .onChange(of: scenePhase) { phase in
        if phase == .active {
          Task { await ingestPendingShareIfNeeded() }
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: .arkAdminOpenMatch)) { _ in
        Task { await ingestPendingShareIfNeeded() }
      }
    }
  }

  private var statusLooksLikeError: Bool {
    let s = status.lowercased()
    return s.contains("fail") || s.contains("error") || s.contains("http") || s.hasPrefix("could not")
      || s.contains("timed out") || s.contains("cannot reach")
  }

  @ViewBuilder
  private func successSection(_ result: SuccessResult) -> some View {
    Section {
      Label("Payment saved", systemImage: "checkmark.circle.fill")
        .foregroundStyle(.green)
        .font(.headline)
      Text("Updated \(result.updatedCount) invoice(s)"
            + (result.photoUploaded ? " · receipt photo attached" : ""))
        .font(.subheadline)
      if let note = result.note, !note.isEmpty {
        Text(note)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }

    Section("Invoice details") {
      ForEach(result.invoices) { inv in
        VStack(alignment: .leading, spacing: 8) {
          Text("#\(inv.transactionId) · \(inv.studentName)")
            .font(.headline)
          Text(invoiceDetailLine(inv))
            .font(.caption)
            .foregroundStyle(.secondary)
          HStack(spacing: 12) {
            Button {
              Task { await previewPDF(inv) }
            } label: {
              Label(
                pdfBusyId == inv.transactionId ? "Loading…" : "Preview PDF",
                systemImage: "doc.richtext"
              )
              .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(pdfBusyId != nil)

            Button {
              Task { await printInvoice(inv) }
            } label: {
              Label("Print", systemImage: "printer")
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(pdfBusyId != nil)
          }
        }
        .padding(.vertical, 4)
      }
    }

    Section {
      Button("Match another payment") {
        resetMatchWorkspace()
      }
      .buttonStyle(.bordered)
      Button("Close", role: .cancel) {
        resetMatchWorkspace()
      }
    }
  }

  @ViewBuilder
  private var matchFormSections: some View {
    Section {
      Text("WhatsApp → Share → Payments. Pick invoices, then Save or Paid. Preview / Print / WA / PDF on each.")
        .font(.caption)
        .foregroundStyle(.secondary)
      PhotosPicker(selection: $pickerItem, matching: .images) {
        Label(busy ? "Working…" : "Or choose photo here", systemImage: "photo")
      }
      .disabled(busy)
      .onChange(of: pickerItem) { item in
        Task { await loadPhoto(item) }
      }
      if let image {
        Image(uiImage: image)
          .resizable()
          .scaledToFit()
          .frame(maxHeight: 100)
          .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
      }
    } header: {
      Text("Payment screenshot")
    }

    if showingMatchForm {
      Section("Payment details (editable)") {
        if !selected.isEmpty {
          ForEach(selectedInvoiceLines) { line in
            VStack(alignment: .leading, spacing: 6) {
              Text("#\(line.transactionId) · \(line.studentName)")
                .font(.subheadline.weight(.medium))
              Text(selectedInvoiceSubtitle(line))
                .font(.caption2)
                .foregroundStyle(.secondary)
              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                  Button {
                    Task { await previewInvoice(line) }
                  } label: {
                    Label(
                      pdfBusyId == line.transactionId ? "…" : "Preview",
                      systemImage: "doc.richtext"
                    )
                    .frame(maxWidth: .infinity)
                  }
                  .disabled(pdfBusyId != nil)

                  Button {
                    Task { await printInvoice(line) }
                  } label: {
                    Label("Print", systemImage: "printer")
                      .frame(maxWidth: .infinity)
                  }
                  .disabled(pdfBusyId != nil)
                }

                HStack(spacing: 8) {
                  Button {
                    Task { await sendWhatsAppMessage(line) }
                  } label: {
                    Label(
                      pdfBusyId == line.transactionId ? "…" : "WhatsApp",
                      systemImage: "message"
                    )
                    .frame(maxWidth: .infinity)
                  }
                  .disabled(pdfBusyId != nil)

                  Button {
                    Task { await shareInvoicePDF(line) }
                  } label: {
                    Label(
                      pdfBusyId == line.transactionId ? "…" : "PDF",
                      systemImage: "square.and.arrow.up"
                    )
                    .frame(maxWidth: .infinity)
                  }
                  .disabled(pdfBusyId != nil)
                }
              }
              .font(.caption)
              .buttonStyle(.bordered)
            }
          }
          Text(
            "Selected \(selected.count) · sum net \(selectedNetSum)"
              + (expectedPayAmount > 0 ? String(format: " · expected pay %.2f", expectedPayAmount) : "")
              + (discountDraft.earlyBird ? " (early bird −$100 each)" : "")
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }

        TextField("Payee", text: $payee)
          .textInputAutocapitalization(.characters)
        TextField("Amount", text: $amountText)
          .keyboardType(.decimalPad)
        if !selected.isEmpty, !amountMatchesExpected, amountValue != nil {
          Text(String(format: "Expected %.2f from selected invoice(s)", expectedPayAmount))
            .font(.caption)
            .foregroundStyle(.orange)
        }
        TextField("Pay date (yyyy-MM-dd)", text: $payDate)
          .textInputAutocapitalization(.never)
          .keyboardType(.numbersAndPunctuation)
        Picker("Bank", selection: $bank) {
          Text("公司 (0)").tag(0)
          Text("私人 (1)").tag(1)
        }
        Picker("Pay type", selection: $payType) {
          Text("Cheque (0)").tag(0)
          Text("Cash (1)").tag(1)
        }
        if payType == 0 {
          TextField("Cheque no.", text: $cheque)
            .textInputAutocapitalization(.never)
          TextField("Bank date (optional)", text: $bankDate)
            .textInputAutocapitalization(.never)
            .keyboardType(.numbersAndPunctuation)
        }
        if let kind = parse?.receiverKind, !kind.isEmpty {
          Text("Receiver: \(kind)")
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        DiscountFieldsPanel(draft: discountDraft, onDiscountChanged: prefillAmountFromSelection)
          .id(discountResetID)

        if !selected.isEmpty {
          if let reason = paidBlockReason ?? saveBlockReason {
            Text(reason)
              .font(.caption)
              .foregroundStyle(.orange)
          }
          HStack(spacing: 12) {
            Button(busy ? "Saving…" : "Save") {
              Task { await submit(markPaid: false) }
            }
            .buttonStyle(.bordered)
            .disabled(!canSave)

            Button(busy ? "Saving…" : "Paid \(selected.count)") {
              Task { await submit(markPaid: true) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canMarkPaid)
          }
          Text(payType == 1
               ? "Paid = cash → status in bank (2). Save keeps current status."
               : "Paid = cheque → paid not banked (1). Save keeps current status.")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }

        if parse != nil || !ocrText.isEmpty {
          Button("Find matching invoices (from photo)") {
            Task { await runMatch() }
          }
          .disabled(busy)
        }

        Button("Close / Restart", role: .destructive) {
          resetMatchWorkspace()
        }
      }
    }

    if !candidates.isEmpty {
      Section {
        ForEach(candidates) { c in
          Toggle(isOn: bindingForCandidate(c.transactionId)) {
            VStack(alignment: .leading, spacing: 2) {
              HStack {
                Text("#\(c.transactionId) · \(c.studentName)")
                if c.reasons.contains("co-pay group") {
                  Text("co-pay")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.2))
                    .cornerRadius(4)
                }
              }
              Text(candidateSubtitle(c))
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
          }
          .disabled(busy)
        }
        if !selected.isEmpty {
          Text("Selected \(selected.count) · sum net \(selectedNetSum)"
                + (amountValue.map { String(format: " · pay %.0f", $0) } ?? ""))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      } header: {
        Text("Photo match · \(selected.count) selected")
      } footer: {
        Text("From WhatsApp screenshot OCR. Or pick any invoice below.")
          .font(.caption2)
      }
    }

    if showingMatchForm {
      Section {
        HStack(spacing: 12) {
          Button {
            if includePaidBrowse { includePaidBrowse = false; Task { await loadBrowseInvoices() } }
          } label: {
            Text("Unpaid only")
              .font(.subheadline.weight(includePaidBrowse ? .regular : .semibold))
              .foregroundStyle(includePaidBrowse ? .secondary : .primary)
          }
          .buttonStyle(.bordered)
          .tint(includePaidBrowse ? .gray : .orange)

          Button {
            if !includePaidBrowse { includePaidBrowse = true; Task { await loadBrowseInvoices() } }
          } label: {
            Text("Include paid")
              .font(.subheadline.weight(includePaidBrowse ? .semibold : .regular))
              .foregroundStyle(includePaidBrowse ? .primary : .secondary)
          }
          .buttonStyle(.bordered)
          .tint(includePaidBrowse ? .orange : .gray)
        }
        TextField("Search student name…", text: $invoiceSearch)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        if browseLoading {
          HStack {
            ProgressView()
            Text("Loading invoices…")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        ForEach(browseDisplayRows) { row in
          BrowseInvoiceRow(
            row: row,
            isSelected: selected.contains(row.transactionId),
            onTap: { toggleSelection(id: row.transactionId) }
          )
        }
        if browsePayments.count > browseDisplayRows.count {
          Text("Showing first \(browseDisplayRows.count) of \(browsePayments.count) — narrow search")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        if !selected.isEmpty {
          Text("Selected \(selected.count) · sum net \(selectedNetSum)"
                + (amountValue.map { String(format: " · pay %.0f", $0) } ?? ""))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      } header: {
        Text("Browse invoices · \(browsePayments.count)")
      } footer: {
        Text("Tap row to select. Selected invoices appear in Payment details above.")
          .font(.caption2)
      }
    }
  }

  private func invoiceDetailLine(_ inv: ConfirmedInvoice) -> String {
    var parts: [String] = []
    if let net = inv.net { parts.append("net $\(net)") }
    parts.append("pay \(inv.payDate)")
    parts.append(inv.bank == 0 ? "公司" : "私人")
    parts.append(inv.payType == 0 ? "cheque" : "cash")
    if inv.earlyBird { parts.append("early bird −$100") }
    else if inv.minus > 0 { parts.append("minus $\(Int(inv.minus))") }
    if !inv.remarks.isEmpty { parts.append(inv.remarks) }
    return parts.joined(separator: " · ")
  }

  private func bindingForCandidate(_ id: Int) -> Binding<Bool> {
    Binding(
      get: { selected.contains(id) },
      set: { on in
        setSelection(id: id, on: on)
      }
    )
  }

  private func toggleSelection(id: Int) {
    setSelection(id: id, on: !selected.contains(id))
  }

  private func setSelection(id: Int, on: Bool) {
    let wasSelected = selected.contains(id)
    guard on != wasSelected else { return }
    var next = selected
    if on {
      next.insert(id)
    } else {
      next.remove(id)
    }
    selected = next
    prefillAmountFromSelection()
  }

  /// Sum net of selected invoices → Amount field (each transaction id counted once).
  private func prefillAmountFromSelection() {
    if selected.isEmpty {
      amountText = ""
      return
    }
    let pay = expectedPayAmount
    amountText = pay > 0 ? String(format: "%.2f", pay) : "0.00"
  }

  private func applyAmount(_ serverOrPending: Double?) {
    if let amt = ReceiptAmountParser.preferAmount(ocrText: ocrText, server: serverOrPending) {
      amountText = String(format: "%.2f", amt)
    }
  }

  private func applyParsed(_ parsed: APIModels.ParseResult) {
    parse = parsed
    payee = parsed.payeeName ?? payee
    applyAmount(parsed.amount)
    payDate = parsed.payDate ?? (payDate.isEmpty ? Self.todayHK() : payDate)
    bank = parsed.bank
  }

  private func resetMatchWorkspace() {
    success = nil
    image = nil
    imageData = nil
    ocrText = ""
    parse = nil
    candidates = []
    selected = []
    browsePayments = []
    invoiceSearch = ""
    includePaidBrowse = false
    payee = ""
    amountText = ""
    payDate = ""
    bank = 1
    payType = 1
    cheque = ""
    bankDate = ""
    pickerItem = nil
    clearDiscountFields()
    status = ""
    Task { await loadBrowseInvoices() }
  }

  private func dismissMatchPanelKeepingSuccess(_ result: SuccessResult) {
    success = result
    image = nil
    imageData = nil
    ocrText = ""
    parse = nil
    candidates = []
    selected = []
    pickerItem = nil
    clearDiscountFields()
    status = ""
    Task { await loadBrowseInvoices() }
  }

  private func ingestPendingShareIfNeeded() async {
    guard !busy, !ingestingShare, SharedSettings.hasPendingMatch else { return }
    ingestingShare = true
    defer { ingestingShare = false }
    guard let pending = SharedSettings.consumePendingMatch() else { return }

    success = nil
    busy = true
    status = "Loading WhatsApp share…"
    defer { busy = false }

    if let data = pending.imageData, let img = UIImage(data: data) {
      image = img.matchPreviewDownsampled()
      imageData = data
    }
    ocrText = pending.ocrText
    payee = pending.payee ?? ""
    applyAmount(pending.amount)
    payDate = pending.payDate ?? Self.todayHK()
    bank = pending.bank
    parse = APIModels.ParseResult(
      payeeName: pending.payee,
      bankRef: nil,
      amount: amountValue,
      payDate: payDate,
      bank: bank,
      receiverKind: "whatsapp-share",
      tokens: [],
      ocrPreview: String(pending.ocrText.prefix(120))
    )
    candidates = []
    selected = []
    clearDiscountFields()
    status = "Shared from WhatsApp — matching invoices…"
    await runMatch(alreadyBusy: true)
  }

  private func loadPhoto(_ item: PhotosPickerItem?) async {
    guard let item else { return }
    success = nil
    busy = true
    status = "OCR…"
    defer { busy = false }
    do {
      guard let data = try await item.loadTransferable(type: Data.self),
            let img = UIImage(data: data) else {
        status = "Could not load image"
        return
      }
      image = img.matchPreviewDownsampled()
      imageData = data
      ocrText = try await VisionOCR.recognizeText(in: img)
      let parsed = try await session.api.parsePhoto(ocrText: ocrText, imageData: data)
      applyParsed(parsed)
      status = "Parsed — matching invoices…"
      candidates = []
      selected = []
      clearDiscountFields()
      await runMatch(alreadyBusy: true)
    } catch {
      if !ocrText.isEmpty {
        applyAmount(nil)
        parse = APIModels.ParseResult(
          payeeName: payee.isEmpty ? nil : payee,
          bankRef: nil,
          amount: amountValue,
          payDate: payDate.isEmpty ? nil : payDate,
          bank: bank,
          receiverKind: "local",
          tokens: [],
          ocrPreview: String(ocrText.prefix(120))
        )
        status = "Parse failed — matching with local OCR…"
        await runMatch(alreadyBusy: true)
      } else {
        status = error.localizedDescription
      }
    }
  }

  private func runMatch(alreadyBusy: Bool = false) async {
    if !alreadyBusy { busy = true }
    status = "Matching…"
    defer { if !alreadyBusy { busy = false } }
    do {
      let res = try await session.api.matchPhoto(
        ocrText: ocrText,
        payeeName: payee.isEmpty ? nil : payee,
        amount: amountValue,
        payDate: payDate.isEmpty ? nil : payDate,
        bank: bank
      )
      if parse == nil { parse = res.parse }
      if payee.isEmpty, let p = res.parse.payeeName { payee = p }
      if amountText.isEmpty {
        applyAmount(res.parse.amount)
      }
      if payDate.isEmpty {
        payDate = res.parse.payDate ?? Self.todayHK()
      }
      candidates = res.candidates
      let priorSelected = selected
      if !res.suggestedTransactionIds.isEmpty {
        selected = priorSelected.union(res.suggestedTransactionIds)
        status = "Pre-selected \(res.suggestedTransactionIds.count) match(es). Browse picks kept. Edit details, then Save or Paid."
      } else if let top = res.candidates.first, top.score >= 40 {
        selected = priorSelected.union([top.transactionId])
        status = "Pre-selected top match. Browse picks kept. Edit amount/date if OCR was wrong."
      } else if priorSelected.isEmpty {
        selected = []
        status = "\(res.candidates.count) candidate(s) — select invoices, then Save or Paid"
      } else {
        status = "\(res.candidates.count) candidate(s) — \(priorSelected.count) invoice(s) still selected from browse"
      }
      if !selected.isEmpty {
        prefillAmountFromSelection()
      }
    } catch {
      status = error.localizedDescription
    }
  }

  private func submit(markPaid: Bool) async {
    if markPaid, let reason = paidBlockReason {
      status = reason
      return
    }
    if !markPaid, let reason = saveBlockReason {
      status = reason
      return
    }
    busy = true
    status = markPaid ? "Marking paid…" : "Saving…"
    defer { busy = false }
    let selectedIds = selected
    let lines = selectedInvoiceLines
    let bankDateTrim = bankDate.trimmingCharacters(in: .whitespacesAndNewlines)
    let chequeTrim = cheque.trimmingCharacters(in: .whitespacesAndNewlines)
    let earlyBirdSaved = discountDraft.earlyBird
    let minusSaved = discountDraft.minusAmount
    let remarksTrim = discountDraft.remarksTrimmed
    let payDateSaved = payDate
    let bankSaved = bank
    let payTypeSaved = payType

    do {
      let items = selectedIds.map { tid -> APIModels.BatchPaymentItem in
        let bankDateValue: String?
        if markPaid {
          // Cash → bank_date = pay_date; cheque → only if user entered bank date.
          if payTypeSaved == 1 {
            bankDateValue = payDateSaved
          } else if !bankDateTrim.isEmpty {
            bankDateValue = bankDateTrim
          } else {
            bankDateValue = nil
          }
        } else {
          // Save: only send bank_date when user typed one (cheque field).
          bankDateValue = !bankDateTrim.isEmpty ? bankDateTrim : nil
        }
        return APIModels.BatchPaymentItem(
          transactionId: tid,
          payDate: payDateSaved,
          payType: payTypeSaved,
          cheque: payTypeSaved == 0 && !chequeTrim.isEmpty ? chequeTrim : nil,
          bank: bankSaved,
          bankDate: bankDateValue,
          remarks: remarksTrim,
          minus: minusSaved
        )
      }
      let res = try await session.api.batchUpdate(bank: bankSaved, markPaid: markPaid, items: items)

      var photoOK = true
      var note: String?
      if let data = imageData {
        for tid in selectedIds {
          do {
            try await session.api.uploadReceiptPhoto(transactionId: tid, imageData: data, payDate: payDateSaved)
          } catch {
            photoOK = false
            note = "Fields saved, but receipt photo upload failed: \(error.localizedDescription)"
          }
        }
      }

      if !payee.isEmpty {
        var byStudent: [Int: Int] = [:]
        for line in lines where line.studentId > 0 {
          byStudent[line.studentId] = line.transactionId
        }
        for (sid, tid) in byStudent {
          _ = try? await session.api.learn(
            studentId: sid,
            payeeName: payee,
            bankRef: parse?.bankRef,
            transactionId: tid,
            ocrText: ocrText
          )
        }
      }

      if !markPaid {
        status = "Saved \(res.updated) invoice(s) — pay status unchanged"
          + (imageData != nil && photoOK ? " · photo attached" : "")
        await loadBrowseInvoices()
        return
      }

      func netAfterDiscount(_ base: Int?) -> Int? {
        guard let base else { return nil }
        if earlyBirdSaved { return max(0, base - 100) }
        if minusSaved > 0 { return max(0, base - Int(minusSaved)) }
        return base
      }

      var invoices: [ConfirmedInvoice] = lines.map {
        ConfirmedInvoice(
          transactionId: $0.transactionId,
          studentId: $0.studentId,
          studentName: $0.studentName,
          net: netAfterDiscount($0.net),
          payDate: payDateSaved,
          bank: bankSaved,
          payType: payTypeSaved,
          minus: minusSaved,
          remarks: remarksTrim,
          earlyBird: earlyBirdSaved
        )
      }
      let display = invoices.isEmpty
        ? selectedIds.map {
          ConfirmedInvoice(
            transactionId: $0,
            studentId: 0,
            studentName: "Invoice",
            net: nil,
            payDate: payDateSaved,
            bank: bankSaved,
            payType: payTypeSaved,
            minus: minusSaved,
            remarks: remarksTrim,
            earlyBird: earlyBirdSaved
          )
        }
        : invoices

      dismissMatchPanelKeepingSuccess(
        SuccessResult(
          updatedCount: res.updated,
          invoices: display,
          photoUploaded: imageData != nil && photoOK,
          note: note
        )
      )
    } catch {
      status = "Save failed: \(error.localizedDescription)"
    }
  }

  private func previewInvoice(_ line: SelectedInvoiceLine) async {
    await previewPDF(transactionId: line.transactionId, studentName: line.studentName)
  }

  private func previewPDF(_ inv: ConfirmedInvoice) async {
    await previewPDF(transactionId: inv.transactionId, studentName: inv.studentName)
  }

  private func previewPDF(transactionId: Int, studentName: String) async {
    pdfBusyId = transactionId
    defer { pdfBusyId = nil }
    do {
      let data = try await session.api.downloadInvoicePDF(transactionId: transactionId)
      pdfPreview = PDFPreviewPayload(
        title: "Invoice #\(transactionId) · \(studentName)",
        data: data
      )
    } catch {
      status = "PDF failed: \(error.localizedDescription)"
      if let s = success {
        success = SuccessResult(
          updatedCount: s.updatedCount,
          invoices: s.invoices,
          photoUploaded: s.photoUploaded,
          note: "PDF preview failed: \(error.localizedDescription)"
        )
      }
    }
  }

  private func printInvoice(_ line: SelectedInvoiceLine) async {
    await printPDF(transactionId: line.transactionId, studentName: line.studentName)
  }

  private func printInvoice(_ inv: ConfirmedInvoice) async {
    await printPDF(transactionId: inv.transactionId, studentName: inv.studentName)
  }

  private func printPDF(transactionId: Int, studentName: String) async {
    pdfBusyId = transactionId
    defer { pdfBusyId = nil }
    do {
      let data = try await session.api.downloadInvoicePDF(transactionId: transactionId)
      do {
        let res = try await session.api.printPortalPDF(
          pdfData: data,
          filename: "invoice-\(transactionId).pdf"
        )
        if res.ok {
          status = res.message ?? "Sent to printer"
          if let s = success {
            success = SuccessResult(
              updatedCount: s.updatedCount,
              invoices: s.invoices,
              photoUploaded: s.photoUploaded,
              note: res.message ?? "Sent to printer"
            )
          }
          return
        }
      } catch {
        // AirPrint fallback
      }
      await MainActor.run {
        PrintHelper.airPrint(pdfData: data, jobName: "Invoice #\(transactionId)")
      }
    } catch {
      status = "Print failed: \(error.localizedDescription)"
      if let s = success {
        success = SuccessResult(
          updatedCount: s.updatedCount,
          invoices: s.invoices,
          photoUploaded: s.photoUploaded,
          note: "Print failed: \(error.localizedDescription)"
        )
      }
    }
  }

  /// Open WhatsApp with invoice message only (no PDF).
  private func sendWhatsAppMessage(_ line: SelectedInvoiceLine) async {
    pdfBusyId = line.transactionId
    defer { pdfBusyId = nil }
    do {
      status = "Opening WhatsApp…"
      let info = try await session.api.invoiceSendInfo(transactionId: line.transactionId)
      let wa = info.whatsapp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !wa.isEmpty else {
        status = "No WhatsApp for \(line.studentName) — add in Students on web."
        return
      }
      await MainActor.run {
        WhatsAppHelper.copyMessage(info.message)
        let opened = WhatsAppHelper.openChat(appLink: info.waAppLink, webLink: info.waWebLink)
        status = opened
          ? "#\(line.transactionId): WhatsApp open · message prefilled (also copied)"
          : "#\(line.transactionId): message copied — open WhatsApp and paste"
      }
    } catch {
      status = "WhatsApp failed: \(error.localizedDescription)"
    }
  }

  /// Download invoice PDF and show share sheet (Files / WhatsApp attach / AirDrop).
  private func shareInvoicePDF(_ line: SelectedInvoiceLine) async {
    pdfBusyId = line.transactionId
    defer { pdfBusyId = nil }
    do {
      status = "Downloading PDF…"
      let pdf = try await session.api.downloadInvoicePDF(transactionId: line.transactionId)
      let url = try WhatsAppHelper.writePDF(data: pdf, transactionId: line.transactionId)
      await MainActor.run {
        sharePDFURL = url
        status = "#\(line.transactionId): PDF ready — share or save"
      }
    } catch {
      status = "PDF failed: \(error.localizedDescription)"
    }
  }

  private func clearDiscountFields() {
    discountDraft.clear()
    discountResetID &+= 1
  }

  private static func todayHK() -> String {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: Date())
  }
}

/// Shared box for discount fields — not Observable, so Form above does not rebuild.
private final class DiscountDraft {
  var earlyBird = false
  var minusText = ""
  var remarks = ""

  var minusAmount: Double {
    if earlyBird { return 100 }
    let t = minusText.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: ",", with: "")
    return Double(t) ?? 0
  }

  var remarksTrimmed: String {
    if earlyBird { return "Early bird discount" }
    return remarks.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func clear() {
    earlyBird = false
    minusText = ""
    remarks = ""
  }
}

/// Early bird as a circular switch control (no insert/remove layout changes).
private struct DiscountFieldsPanel: View {
  let draft: DiscountDraft
  var onDiscountChanged: (() -> Void)? = nil

  @State private var earlyBird = false
  @State private var minusText = ""
  @State private var remarks = ""

  var body: some View {
    Toggle(isOn: earlyBirdBinding) {
      Text("Early bird −$100")
    }
    .toggleStyle(.switch)
    .tint(.orange)
    .transaction { $0.animation = nil }

    TextField("Minus $", text: $minusText)
      .keyboardType(.decimalPad)
      .disabled(earlyBird)
      .onChange(of: minusText) {
        if !earlyBird { draft.minusText = $0 }
        onDiscountChanged?()
      }

    TextField("Remarks", text: $remarks)
      .disabled(earlyBird)
      .onChange(of: remarks) { if !earlyBird { draft.remarks = $0 } }
      .onAppear { syncFromDraft() }
  }

  private var earlyBirdBinding: Binding<Bool> {
    Binding(
      get: { earlyBird },
      set: { applyEarlyBird($0) }
    )
  }

  private func syncFromDraft() {
    earlyBird = draft.earlyBird
    if draft.earlyBird {
      minusText = "100"
      remarks = "Early bird discount"
    } else {
      minusText = draft.minusText
      remarks = draft.remarks
    }
  }

  private func applyEarlyBird(_ on: Bool) {
    earlyBird = on
    draft.earlyBird = on
    if on {
      minusText = "100"
      remarks = "Early bird discount"
      draft.minusText = "100"
      draft.remarks = "Early bird discount"
    } else {
      minusText = ""
      remarks = ""
      draft.minusText = ""
      draft.remarks = ""
    }
    onDiscountChanged?()
  }
}

/// Tap row with circle (not UISwitch) — fast even in a long Form list.
private struct BrowseInvoiceRow: View {
  let row: APIModels.PaymentRow
  let isSelected: Bool
  var onTap: () -> Void

  var body: some View {
    Button(action: onTap) {
      HStack(spacing: 12) {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(isSelected ? Color.orange : Color.secondary)
          .imageScale(.large)
        VStack(alignment: .leading, spacing: 2) {
          Text("#\(row.transactionId) · \(row.studentName)")
            .foregroundStyle(.primary)
          Text(subtitle)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        Spacer()
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var subtitle: String {
    let status = ["unpaid", "paid", "in bank"][min(max(row.payStatus, 0), 2)]
    var parts = ["net \(row.net.map(String.init) ?? "—")", status]
    if let period = LessonPeriodFormat.label(row.month) { parts.append(period) }
    if let cls = row.classList?.trimmingCharacters(in: .whitespacesAndNewlines), !cls.isEmpty {
      parts.append(cls)
    }
    if row.hasReceiptPhoto { parts.append("has photo") }
    return parts.joined(separator: " · ")
  }
}

private extension UIImage {
  /// Lightweight Form preview — full WhatsApp resolution made layouts hitch.
  func matchPreviewDownsampled(maxSide: CGFloat = 480) -> UIImage {
    let w = size.width, h = size.height
    let longest = max(w, h)
    guard longest > maxSide, longest > 0 else { return self }
    let scale = maxSide / longest
    let newSize = CGSize(width: floor(w * scale), height: floor(h * scale))
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
      draw(in: CGRect(origin: .zero, size: newSize))
    }
  }
}
