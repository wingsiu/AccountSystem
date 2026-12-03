import Foundation

/// Client-side amount extraction from payment-screenshot OCR.
/// Prefer this over the NAS parser when the server image is older (e.g. 1,440 → 440).
enum ReceiptAmountParser {
  static func extractAmount(from text: String) -> Double? {
    var normalized = text
      .replacingOccurrences(of: "，", with: ",")
      .replacingOccurrences(of: "＄", with: "$")
      .replacingOccurrences(of: "港幣", with: "HKD")
      .replacingOccurrences(of: "港元", with: "HKD")
    normalized = normalized.replacingOccurrences(
      of: #"(\d{1,3})(\s+)(\d{3})(?=[\s.]|$)"#,
      with: "$1,$3",
      options: .regularExpression
    )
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
    return candidates.max(by: {
      if $0.score != $1.score { return $0.score < $1.score }
      return $0.value < $1.value
    })?.value
  }

  /// Prefer local parse when server looks truncated (440 vs 1,440) or missing.
  static func preferAmount(ocrText: String, server: Double?) -> Double? {
    let local = extractAmount(from: ocrText)
    switch (local, server) {
    case (let l?, let s?):
      let li = Int(round(l))
      let si = Int(round(s))
      if li == si { return l }
      // Server lost a leading digit: 440 from 1440, 440 from 2440, etc.
      if si > 0, li > si, String(li).hasSuffix(String(si)) { return l }
      // Prefer higher-confidence local when clearly larger (tuition vs fee).
      if l >= s * 2 { return l }
      return max(l, s)
    case (let l?, nil):
      return l
    case (nil, let s?):
      return s
    default:
      return nil
    }
  }

  private static func parseMoneyToken(_ raw: String) -> Double? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.range(of: #"^\d{1,3}(\s\d{3})+(\.\d{1,2})?$"#, options: .regularExpression) != nil {
      s = s.replacingOccurrences(of: " ", with: "")
    }
    s = s.replacingOccurrences(of: ",", with: "")
    s = s.replacingOccurrences(of: #"[^0-9.]"#, with: "", options: .regularExpression)
    if let dot = s.firstIndex(of: ".") {
      let head = s[..<dot]
      let tail = s[s.index(after: dot)...].filter(\.isNumber)
      s = String(head) + "." + String(tail.prefix(2))
    }
    guard let v = Double(s), v > 0 else { return nil }
    return v
  }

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
}
