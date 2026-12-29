import Foundation
import Vapor

/// Learned payee / payer hints from receipt-photo OCR + manual teaches
/// (`backend/data/payer-fingerprints.json`). Links bank-statement FPS text → students.
enum PayerFingerprintStore {
  struct TxFingerprint {
    var studentId: Int?
    var studentName: String?
    var payeeTokens: [String]
    var payeeNames: [String]
  }

  struct LearnResult: Content {
    var ok: Bool
    var studentId: Int
    var payeeNames: [String]
    var payeeNameCount: Int
    var tokenCount: Int
    var sampleCount: Int
    var enough: Bool
    var progressLabel: String
    enum CodingKeys: String, CodingKey {
      case ok
      case studentId = "student_id"
      case payeeNames = "payee_names"
      case payeeNameCount = "payee_name_count"
      case tokenCount = "token_count"
      case sampleCount = "sample_count"
      case enough
      case progressLabel = "progress_label"
    }
  }

  /// Enough when we have ≥2 distinct payee names and ≥3 tokens, or ≥3 samples with ≥1 payee.
  static let minPayeeNames = 2
  static let minTokens = 3
  static let minSamplesIfSinglePayee = 3

  static func isEnough(payeeNameCount: Int, tokenCount: Int, sampleCount: Int) -> Bool {
    if payeeNameCount >= minPayeeNames && tokenCount >= minTokens { return true }
    if sampleCount >= minSamplesIfSinglePayee && payeeNameCount >= 1 && tokenCount >= minTokens {
      return true
    }
    return false
  }

  static func progressLabel(payeeNameCount: Int, tokenCount: Int, sampleCount: Int) -> String {
    if isEnough(payeeNameCount: payeeNameCount, tokenCount: tokenCount, sampleCount: sampleCount) {
      return "Enough (\(payeeNameCount) payees, \(tokenCount) tokens, \(sampleCount) photos)"
    }
    return "Need more: \(payeeNameCount)/\(minPayeeNames) payees · \(tokenCount)/\(minTokens) tokens · \(sampleCount) photos"
  }

  static func progress(forStudentId studentId: Int) -> (payeeNames: Int, tokens: Int, samples: Int, enough: Bool, label: String) {
    reloadIfNeeded()
    lock.lock()
    defer { lock.unlock() }
    let fp = cache?.byStudent[studentId]
    let names = fp?.payeeNames.count ?? 0
    let tokens = fp?.payeeTokens.count ?? 0
    // sample count from files array in raw JSON
    var samples = 0
    if let data = try? Data(contentsOf: fileURL()),
       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       let byStudent = root["by_student"] as? [String: [String: Any]],
       let row = byStudent[String(studentId)] {
      samples = (row["files"] as? [String])?.count ?? 0
      let taught = row["sample_count"] as? Int ?? (row["sample_count"] as? NSNumber)?.intValue
      if let taught, taught > samples { samples = taught }
    }
    let enough = isEnough(payeeNameCount: names, tokenCount: tokens, sampleCount: samples)
    return (names, tokens, samples, enough, progressLabel(payeeNameCount: names, tokenCount: tokens, sampleCount: samples))
  }

  private static let stop: Set<String> = [
    "THE", "AND", "FOR", "FROM", "WITH", "THIS", "THAT", "ARE", "WAS", "WERE",
    "YOU", "YOUR", "OUR", "HAS", "HAVE", "HAD", "BANK", "CHINA", "HONG", "KONG",
    "LIMITED", "LTD", "EDUCATION", "ARK", "ALPHA", "SIR", "EDU", "TRANSFER",
    "PAYMENT", "AMOUNT", "HKD", "FPS", "ID", "REF", "REFERENCE", "NUMBER",
    "DATE", "TIME", "SUCCESS", "SUCCESSFUL", "TRANSACTION", "TO", "OTHER",
    "LOCAL", "ACCOUNT", "CURRENT", "SAVINGS", "MESSAGE", "PAYEE", "DEFAULT",
    "INVOICE", "INV", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV",
    "DEC", "TUITION", "FEE", "FEES", "SAVING",
  ]

  private static var cache: (url: URL, mtime: Date?, byTx: [Int: TxFingerprint], byStudent: [Int: TxFingerprint])?
  private static let lock = NSLock()

  static func fileURL() -> URL {
    let photos = ReceiptPhotoStore.directory()
    return photos.deletingLastPathComponent().appendingPathComponent("payer-fingerprints.json")
  }

  // MARK: - Token helpers

  static func nameTokens(_ name: String?) -> [String] {
    guard let name, !name.isEmpty else { return [] }
    let upper = name.uppercased()
    var out: [String] = []
    var current = ""
    for ch in upper {
      if ch.isLetter || ch.isNumber {
        current.append(ch)
      } else if !current.isEmpty {
        if current.count >= 3 && !stop.contains(current) { out.append(current) }
        current = ""
      }
    }
    if current.count >= 3 && !stop.contains(current) { out.append(current) }
    return Array(Set(out))
  }

  static func normalizePayeeName(_ raw: String?) -> String? {
    guard let raw else { return nil }
    var cleaned = raw
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    // Prefer FPS/NAME/ payload when full bank description is passed
    if let m = cleaned.range(of: #"FPS/([^/]+)/"#, options: [.regularExpression, .caseInsensitive]) {
      let full = String(cleaned[m])
      if let inner = full.split(separator: "/").dropFirst().first {
        cleaned = String(inner).trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
    cleaned = cleaned.replacingOccurrences(of: #"^轉賬交易\s*"#, with: "", options: .regularExpression)
    guard cleaned.count >= 2 else { return nil }
    let upper = cleaned.uppercased()
    let tokens = nameTokens(upper)
    guard !tokens.isEmpty else { return nil }
    return upper
  }

  // MARK: - Load / cache

  private static func loadMutableJSON() -> [String: Any] {
    let url = fileURL()
    if let data = try? Data(contentsOf: url),
       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
      return obj
    }
    return [
      "generated_at": ISO8601DateFormatter().string(from: Date()),
      "by_student": [String: Any](),
      "by_transaction": [String: Any](),
      "token_to_students": [String: Any](),
      "account_mask_to_students": [String: Any](),
      "inv_hints": [String: Any](),
    ]
  }

  private static func saveMutableJSON(_ root: [String: Any]) throws {
    var out = root
    out["generated_at"] = ISO8601DateFormatter().string(from: Date())
    let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
    let url = fileURL()
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try data.write(to: url, options: .atomic)
    lock.lock()
    cache = nil
    lock.unlock()
  }

  static func reloadIfNeeded() {
    lock.lock()
    defer { lock.unlock() }
    let url = fileURL()
    let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    if let c = cache, c.url == url, c.mtime == mtime { return }

    guard let data = try? Data(contentsOf: url),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      cache = (url, mtime, [:], [:])
      return
    }

    var byTx: [Int: TxFingerprint] = [:]
    if let map = root["by_transaction"] as? [String: [String: Any]] {
      for (k, row) in map {
        guard let tid = Int(k) else { continue }
        byTx[tid] = TxFingerprint(
          studentId: row["student_id"] as? Int ?? (row["student_id"] as? NSNumber)?.intValue,
          studentName: row["student_name"] as? String,
          payeeTokens: (row["payee_tokens"] as? [String]) ?? [],
          payeeNames: (row["payee_names"] as? [String]) ?? []
        )
      }
    }

    var byStudent: [Int: TxFingerprint] = [:]
    if let map = root["by_student"] as? [String: [String: Any]] {
      for (k, row) in map {
        guard let sid = Int(k) ?? (row["student_id"] as? Int) ?? (row["student_id"] as? NSNumber)?.intValue
        else { continue }
        var tokens = Set<String>()
        for key in ["name_tokens", "payee_tokens", "ocr_tokens"] {
          for t in (row[key] as? [String]) ?? [] { tokens.insert(t.uppercased()) }
        }
        byStudent[sid] = TxFingerprint(
          studentId: sid,
          studentName: row["student_name"] as? String,
          payeeTokens: Array(tokens),
          payeeNames: (row["payee_names"] as? [String]) ?? []
        )
      }
    }

    cache = (url, mtime, byTx, byStudent)
  }

  static func forTransaction(_ transactionId: Int) -> TxFingerprint? {
    reloadIfNeeded()
    lock.lock(); defer { lock.unlock() }
    return cache?.byTx[transactionId]
  }

  static func forStudent(_ studentId: Int) -> TxFingerprint? {
    reloadIfNeeded()
    lock.lock(); defer { lock.unlock() }
    return cache?.byStudent[studentId]
  }

  /// Score bank-statement FPS / description against fingerprint for this invoice.
  static func bankHintScore(hintText: String?, transactionId: Int, studentName: String?) -> Int {
    guard let raw = hintText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return 0
    }
    reloadIfNeeded()
    let hint = raw.uppercased()
    var score = 0

    lock.lock()
    let txFp = cache?.byTx[transactionId]
    // Always merge student-level fingerprints (bank FPS taught on any invoice for that student)
    let studentFp: TxFingerprint? = {
      if let sid = txFp?.studentId, let s = cache?.byStudent[sid] { return s }
      guard let name = studentName, !name.isEmpty else { return nil }
      return cache?.byStudent.values.first {
        ($0.studentName ?? "").caseInsensitiveCompare(name) == .orderedSame
      }
    }()
    lock.unlock()

    var payeeNames = Set((txFp?.payeeNames ?? []).map { $0.uppercased() })
    for n in studentFp?.payeeNames ?? [] { payeeNames.insert(n.uppercased()) }
    var payeeTokens = Set((txFp?.payeeTokens ?? []).map { $0.uppercased() })
    for t in studentFp?.payeeTokens ?? [] { payeeTokens.insert(t.uppercased()) }

    for name in payeeNames {
      let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard n.count >= 4 else { continue }
      // Prefer full-phrase bank FPS matches (e.g. MISS CHU HUILI)
      if hint.contains(n) || n.contains(hint) {
        score += n.split(whereSeparator: { $0.isWhitespace }).count >= 2 ? 20 : 12
      }
    }

    let hintTokens = Set(
      hint.split { !$0.isLetter && !$0.isNumber }
        .map { String($0).uppercased() }
        .filter { $0.count >= 3 }
    )
    // Skip ultra-common title tokens alone
    let weak: Set<String> = ["MISS", "MR", "MRS", "MS"]
    for tok in payeeTokens {
      let t = tok.uppercased()
      if weak.contains(t) { continue }
      if hintTokens.contains(t) || hint.contains(t) {
        score += t.count >= 5 ? 6 : 3
      }
    }

    if let sn = studentName?.uppercased(), !sn.isEmpty {
      if hint.contains(sn) { score += 8 }
      for part in sn.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
        let p = String(part).uppercased()
        if p.count >= 3 && hint.contains(p) { score += 2 }
      }
    }
    return score
  }

  // MARK: - Learn / teach

  /// Persist a bank FPS / payee name against a student (and optional invoice).
  @discardableResult
  static func learn(
    studentId: Int,
    studentName: String?,
    transactionId: Int?,
    payeeName: String?,
    extraHintText: String? = nil,
    ocrText: String? = nil
  ) throws -> LearnResult {
    guard let primary = normalizePayeeName(payeeName)
            ?? normalizePayeeName(extraHintText)
            ?? normalizePayeeName(ocrText) else {
      throw Abort(.badRequest, reason: "payee_name required")
    }

    var root = loadMutableJSON()
    var byStudent = (root["by_student"] as? [String: [String: Any]]) ?? [:]
    var byTx = (root["by_transaction"] as? [String: [String: Any]]) ?? [:]
    var tokenIndex = (root["token_to_students"] as? [String: [Int]]) ?? [:]

    let sidKey = String(studentId)
    var row = byStudent[sidKey] ?? [
      "student_id": studentId,
      "student_name": studentName ?? "",
      "name_tokens": nameTokens(studentName),
      "ocr_tokens": [String](),
      "payee_tokens": [String](),
      "payee_names": [String](),
      "account_masks": [String](),
      "transaction_ids": [Int](),
      "files": [String](),
      "sample_count": 0,
    ]
    if let studentName, !(studentName.isEmpty), ((row["student_name"] as? String) ?? "").isEmpty {
      row["student_name"] = studentName
      row["name_tokens"] = nameTokens(studentName)
    }

    var names = (row["payee_names"] as? [String]) ?? []
    if !names.contains(where: { $0.caseInsensitiveCompare(primary) == .orderedSame }) {
      names.append(primary)
    }
    // Also absorb extra hint phrases
    if let extra = normalizePayeeName(extraHintText),
       extra != primary,
       !names.contains(where: { $0.caseInsensitiveCompare(extra) == .orderedSame }) {
      names.append(extra)
    }
    row["payee_names"] = names

    var payeeTokens = Set(((row["payee_tokens"] as? [String]) ?? []).map { $0.uppercased() })
    for n in names {
      for t in nameTokens(n) { payeeTokens.insert(t) }
    }
    for t in nameTokens(studentName) { payeeTokens.insert(t) }

    var ocrTokens = Set(((row["ocr_tokens"] as? [String]) ?? []).map { $0.uppercased() })
    if let ocrText, !ocrText.isEmpty {
      for t in nameTokens(ocrText) {
        ocrTokens.insert(t)
        payeeTokens.insert(t)
      }
    }
    row["ocr_tokens"] = Array(ocrTokens).sorted()
    row["payee_tokens"] = Array(payeeTokens).sorted()

    let prevSamples = (row["sample_count"] as? Int)
      ?? (row["sample_count"] as? NSNumber)?.intValue
      ?? ((row["files"] as? [String])?.count ?? 0)
    let sampleCount = prevSamples + 1
    row["sample_count"] = sampleCount
    var files = (row["files"] as? [String]) ?? []
    let stamp = ISO8601DateFormatter().string(from: Date())
    files.append("train-\(stamp)")
    row["files"] = files

    if let tid = transactionId {
      var tids = (row["transaction_ids"] as? [Int]) ?? []
      if !tids.contains(tid) { tids.append(tid) }
      row["transaction_ids"] = tids
    }

    byStudent[sidKey] = row

    // Propagate bank payee names to ALL invoices for this student (not only the taught one)
    let allTids = Set(((row["transaction_ids"] as? [Int]) ?? []) + (transactionId.map { [$0] } ?? []))
    for tid in allTids {
      var prev = byTx[String(tid)] ?? [:]
      prev["transaction_id"] = tid
      prev["student_id"] = studentId
      prev["student_name"] = row["student_name"] as? String ?? studentName ?? ""
      prev["payee_names"] = names
      var tok = Set(((prev["payee_tokens"] as? [String]) ?? []).map { $0.uppercased() })
      for t in payeeTokens { tok.insert(t) }
      prev["payee_tokens"] = Array(tok).sorted()
      if prev["account_masks"] == nil {
        prev["account_masks"] = (row["account_masks"] as? [String]) ?? []
      }
      byTx[String(tid)] = prev
    }

    // Also refresh any other by_transaction rows already pointing at this student
    for (k, var prev) in byTx {
      let sid = prev["student_id"] as? Int ?? (prev["student_id"] as? NSNumber)?.intValue
      guard sid == studentId else { continue }
      prev["payee_names"] = names
      var tok = Set(((prev["payee_tokens"] as? [String]) ?? []).map { $0.uppercased() })
      for t in payeeTokens { tok.insert(t) }
      prev["payee_tokens"] = Array(tok).sorted()
      byTx[k] = prev
    }

    byStudent[sidKey] = row

    // Index rare-ish tokens
    for t in payeeTokens {
      var list = tokenIndex[t] ?? []
      if !list.contains(studentId) { list.append(studentId) }
      tokenIndex[t] = list
    }

    root["by_student"] = byStudent
    root["by_transaction"] = byTx
    root["token_to_students"] = tokenIndex
    try saveMutableJSON(root)

    let enough = isEnough(
      payeeNameCount: names.count,
      tokenCount: payeeTokens.count,
      sampleCount: sampleCount
    )
    return LearnResult(
      ok: true,
      studentId: studentId,
      payeeNames: names,
      payeeNameCount: names.count,
      tokenCount: payeeTokens.count,
      sampleCount: sampleCount,
      enough: enough,
      progressLabel: progressLabel(
        payeeNameCount: names.count,
        tokenCount: payeeTokens.count,
        sampleCount: sampleCount
      )
    )
  }

  /// Wipe learned payee fingerprints for a student so they can be retrained.
  @discardableResult
  static func reset(studentId: Int) throws -> LearnResult {
    var root = loadMutableJSON()
    var byStudent = (root["by_student"] as? [String: [String: Any]]) ?? [:]
    var byTx = (root["by_transaction"] as? [String: [String: Any]]) ?? [:]
    var tokenIndex = (root["token_to_students"] as? [String: [Int]]) ?? [:]

    let sidKey = String(studentId)
    let hadRow = byStudent[sidKey] != nil
    byStudent.removeValue(forKey: sidKey)

    for (k, var prev) in byTx {
      let sid = prev["student_id"] as? Int ?? (prev["student_id"] as? NSNumber)?.intValue
      guard sid == studentId else { continue }
      prev["payee_names"] = [String]()
      prev["payee_tokens"] = [String]()
      prev["ocr_tokens"] = [String]()
      byTx[k] = prev
    }

    for (token, list) in tokenIndex {
      let filtered = list.filter { $0 != studentId }
      if filtered.isEmpty {
        tokenIndex.removeValue(forKey: token)
      } else {
        tokenIndex[token] = filtered
      }
    }

    root["by_student"] = byStudent
    root["by_transaction"] = byTx
    root["token_to_students"] = tokenIndex
    try saveMutableJSON(root)

    // Drop in-memory cache so next suggest/progress sees the wipe.
    lock.lock()
    cache = nil
    lock.unlock()

    return LearnResult(
      ok: true,
      studentId: studentId,
      payeeNames: [],
      payeeNameCount: 0,
      tokenCount: 0,
      sampleCount: 0,
      enough: false,
      progressLabel: hadRow
        ? "Cleared — add correct photos"
        : "No fingerprint stored — ready to train"
    )
  }
}
