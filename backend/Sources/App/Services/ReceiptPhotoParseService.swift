import Foundation
import Vapor

/// Parse payment-screenshot OCR text: payee, amount, date, bank (0=公司 / 1=私人).
enum ReceiptPhotoParseService {
  /// Known Ark / company FPS & account IDs (digits only for compare).
  static let companyReceiverIDs: Set<String> = {
    var ids: Set<String> = [
      "104063219",
      "35500092190",
      "01235500092190",
      "0123550009219",
    ]
    if let extra = Environment.get("ARK_RECEIVER_IDS") {
      for part in extra.split(separator: ",") {
        let d = part.filter(\.isNumber)
        if !d.isEmpty { ids.insert(String(d)) }
      }
    }
    return ids
  }()

  static let companyReceiverNames: [String] = [
    "ARK EDUCATION",
    "ARK EDUCATION LIMITED",
    "ARK EDU",
  ]

  struct ParseResult: Content {
    var payeeName: String?
    var bankRef: String?
    var amount: Double?
    var payDate: String?
    var bank: Int
    var receiverKind: String
    var tokens: [String]
    var ocrPreview: String
    enum CodingKeys: String, CodingKey {
      case payeeName = "payee_name"
      case bankRef = "bank_ref"
      case amount
      case payDate = "pay_date"
      case bank
      case receiverKind = "receiver_kind"
      case tokens
      case ocrPreview = "ocr_preview"
    }
  }

  static func parse(ocrText: String) -> ParseResult {
    let text = ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
    let upper = text.uppercased()
    let (kind, bank) = classifyBank(upper: upper, raw: text)
    let payee = extractPayee(from: text, upper: upper)
    let amount = extractAmount(from: text)
    let payDate = extractDate(from: text)
    let bankRef = extractBankRef(from: text)
    let tokens = PayerFingerprintStore.nameTokens(payee ?? text)
    let preview = String(text.prefix(800))
    return ParseResult(
      payeeName: payee,
      bankRef: bankRef,
      amount: amount,
      payDate: payDate,
      bank: bank,
      receiverKind: kind,
      tokens: tokens,
      ocrPreview: preview
    )
  }

  /// company → bank 0; payme / personal / unknown → bank 1
  static func classifyBank(upper: String, raw: String) -> (kind: String, bank: Int) {
    let digits = raw.filter(\.isNumber)
    for id in companyReceiverIDs {
      if digits.contains(id) || upper.replacingOccurrences(of: " ", with: "").contains(id) {
        return ("company", 0)
      }
    }
    for name in companyReceiverNames {
      if upper.contains(name) { return ("company", 0) }
    }
    // "To: Ark Education" style
    if upper.contains("ARK") && (upper.contains("EDUCATION") || upper.contains("EDU")) {
      return ("company", 0)
    }
    if upper.contains("PAYME") || upper.contains("PAY ME") {
      return ("payme", 1)
    }
    if upper.contains("PERSONAL") || upper.contains("私人") {
      return ("personal", 1)
    }
    return ("unknown", 1)
  }

  static func extractPayee(from text: String, upper: String) -> String? {
    // FPS/NAME/
    if let m = text.range(of: #"FPS/([^/\n]+)/"#, options: [.regularExpression, .caseInsensitive]) {
      let full = String(text[m])
      if let inner = full.split(separator: "/").dropFirst().first {
        let name = String(inner).trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count >= 2 { return PayerFingerprintStore.normalizePayeeName(name) ?? name.uppercased() }
      }
    }
    // From / Payer / 付款人 / 轉賬至 patterns for payer (not receiver)
    let patterns = [
      #"(?i)(?:from|payer|付款人|轉出帳戶名稱|轉賬人)\s*[:：]?\s*([A-Za-z\u4e00-\u9fff][A-Za-z\u4e00-\u9fff' .\-]{1,48})"#,
      #"(?i)(?:recipient|payee|收款人|受款人)\s*[:：]?\s*([A-Za-z\u4e00-\u9fff][A-Za-z\u4e00-\u9fff' .\-]{1,48})"#,
    ]
    for pat in patterns {
      if let m = text.range(of: pat, options: .regularExpression) {
        let matched = String(text[m])
        if let colon = matched.range(of: #"[:：]"#, options: .regularExpression) {
          let name = matched[colon.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
          if let n = PayerFingerprintStore.normalizePayeeName(name) { return n }
          if name.count >= 2 { return name.uppercased() }
        }
      }
    }
    // MISS / MR / MRS NAME
    if let m = text.range(
      of: #"\b((?:MISS|MR|MRS|MS)\s+[A-Z][A-Za-z' \-]{2,40})"#,
      options: [.regularExpression, .caseInsensitive]
    ) {
      let name = String(text[m]).trimmingCharacters(in: .whitespacesAndNewlines)
      return PayerFingerprintStore.normalizePayeeName(name) ?? name.uppercased()
    }
    return PayerFingerprintStore.normalizePayeeName(text)
  }

  static func extractAmount(from text: String) -> Double? {
    // Normalize common OCR glitches before matching.
    var normalized = text
      .replacingOccurrences(of: "，", with: ",") // fullwidth comma
      .replacingOccurrences(of: "＄", with: "$")
      .replacingOccurrences(of: "港幣", with: "HKD")
      .replacingOccurrences(of: "港元", with: "HKD")
    // "HKD 1 440" / "1 440.00" → thousands space
    normalized = normalized.replacingOccurrences(
      of: #"(\d{1,3})(\s+)(\d{3})(?=[\s.]|$)"#,
      with: "$1,$3",
      options: .regularExpression
    )
    // OCR sometimes turns leading "1," into "l," / "I," / "|,"
    normalized = normalized.replacingOccurrences(
      of: #"(?i)(HKD|HK\$)\s*[Il|]\s*,\s*(\d{3})"#,
      with: "$1 1,$2",
      options: .regularExpression
    )
    normalized = normalized.replacingOccurrences(
      of: #"(?i)(?:^|[\s$])[Il|]\s*,\s*(\d{3})"#,
      with: " 1,$1",
      options: .regularExpression
    )

    // (pattern, score) — higher score preferred; tie-break by larger amount.
    // Important: allow 4–6 digit amounts WITHOUT commas (OCR often drops commas).
    let patterns: [(String, Int)] = [
      (
        #"(?i)(?:amount|總額|金額|实付|實付|支付金額|轉賬金額|轉帳金額)\s*[:：]?\s*(?:HKD|HK\$|\$|港幣)?\s*([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]{3,6}(?:\.[0-9]{1,2})?)"#,
        80
      ),
      (
        #"(?i)(?:HKD|HK\$|港幣)\s*[:：]?\s*([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]{3,6}(?:\.[0-9]{1,2})?)"#,
        70
      ),
      (
        #"(?i)\$\s*([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]{4,6}(?:\.[0-9]{1,2})?)"#,
        50
      ),
      (#"\b([0-9]{1,3},[0-9]{3}(?:\.[0-9]{1,2})?)\b"#, 40),
      (#"\b([0-9]{3,5}\.[0-9]{2})\b"#, 15),
    ]

    var candidates: [(value: Double, score: Int)] = []
    for (pat, score) in patterns {
      for token in regexCaptureGroups(in: normalized, pattern: pat) {
        if let v = parseMoneyToken(token), v >= 50, v < 500_000 {
          candidates.append((v, score))
        }
      }
    }

    guard !candidates.isEmpty else { return nil }
    // Prefer higher score; among equals prefer the larger amount (tuition > fees).
    return candidates.max(by: {
      if $0.score != $1.score { return $0.score < $1.score }
      return $0.value < $1.value
    })?.value
  }

  /// Parse "1,440.00" / "1440" / "1 440" → Double.
  private static func parseMoneyToken(_ raw: String) -> Double? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.range(of: #"^\d{1,3}(\s\d{3})+(\.\d{1,2})?$"#, options: .regularExpression) != nil {
      s = s.replacingOccurrences(of: " ", with: "")
    }
    s = s.replacingOccurrences(of: ",", with: "")
    s = s.replacingOccurrences(of: #"[^0-9.]"#, with: "", options: .regularExpression)
    // Keep only first decimal point
    if let dot = s.firstIndex(of: ".") {
      let head = s[..<dot]
      let tail = s[s.index(after: dot)...].filter(\.isNumber)
      s = String(head) + "." + String(tail.prefix(2))
    }
    guard let v = Double(s), v > 0 else { return nil }
    return v
  }

  /// All capture-group-1 matches for a pattern (not just the first).
  private static func regexCaptureGroups(in text: String, pattern: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
    let ns = text as NSString
    let full = NSRange(location: 0, length: ns.length)
    return re.matches(in: text, options: [], range: full).compactMap { match in
      guard match.numberOfRanges >= 2 else { return nil }
      let r = match.range(at: 1)
      guard r.location != NSNotFound else { return nil }
      return ns.substring(with: r)
    }
  }

  static func extractDate(from text: String) -> String? {
    // yyyy-mm-dd / yyyy/mm/dd / dd/mm/yyyy
    let patterns: [(String, (String) -> String?)] = [
      (#"\b(20[2-3][0-9])[-/.](0?[1-9]|1[0-2])[-/.](0?[1-9]|[12][0-9]|3[01])\b"#, { s in
        let parts = s.split { !$0.isNumber }.map(String.init)
        guard parts.count >= 3 else { return nil }
        return String(format: "%04d-%02d-%02d", Int(parts[0])!, Int(parts[1])!, Int(parts[2])!)
      }),
      (#"\b(0?[1-9]|[12][0-9]|3[01])[-/.](0?[1-9]|1[0-2])[-/.](20[2-3][0-9])\b"#, { s in
        let parts = s.split { !$0.isNumber }.map(String.init)
        guard parts.count >= 3 else { return nil }
        return String(format: "%04d-%02d-%02d", Int(parts[2])!, Int(parts[1])!, Int(parts[0])!)
      }),
    ]
    for (pat, fmt) in patterns {
      if let m = text.range(of: pat, options: .regularExpression) {
        if let out = fmt(String(text[m])) { return out }
      }
    }
    return nil
  }

  static func extractBankRef(from text: String) -> String? {
    let patterns = [
      #"(?i)(?:ref(?:erence)?|交易編號|參考編號)\s*[:：#]?\s*([A-Z0-9\-]{6,32})"#,
      #"\b([0-9]{10,20})\b"#,
    ]
    for pat in patterns {
      if let m = text.range(of: pat, options: .regularExpression) {
        let matched = String(text[m])
        let cleaned = matched
          .replacingOccurrences(of: #"(?i)ref(?:erence)?|交易編號|參考編號"#, with: "", options: .regularExpression)
          .trimmingCharacters(in: CharacterSet(charactersIn: ":：# ").union(.whitespacesAndNewlines))
        if cleaned.count >= 6 { return cleaned.uppercased() }
      }
    }
    return nil
  }
}
