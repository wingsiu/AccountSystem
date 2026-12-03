import Foundation

/// Client-side preview of server bank rules (Ark/company → 0, PayMe/personal → 1).
enum BankClassifier {
  static let companyIDs: Set<String> = [
    "104063219",
    "35500092190",
    "01235500092190",
    "0123550009219",
  ]

  static func classify(ocrText: String) -> (bank: Int, kind: String) {
    let upper = ocrText.uppercased()
    let digits = ocrText.filter(\.isNumber)
    for id in companyIDs where digits.contains(id) {
      return (0, "company")
    }
    if upper.contains("ARK EDUCATION") || (upper.contains("ARK") && upper.contains("EDUCATION")) {
      return (0, "company")
    }
    if upper.contains("PAYME") || upper.contains("PAY ME") {
      return (1, "payme")
    }
    return (1, "unknown")
  }
}
