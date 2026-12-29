import UIKit

enum WhatsAppHelper {
  @MainActor
  static func copyMessage(_ message: String) {
    UIPasteboard.general.string = message
  }

  /// Opens WhatsApp app if installed, otherwise wa.me in Safari.
  @MainActor
  @discardableResult
  static func openChat(appLink: String?, webLink: String?) -> Bool {
    if let appLink, let url = URL(string: appLink), UIApplication.shared.canOpenURL(url) {
      UIApplication.shared.open(url)
      return true
    }
    if let webLink, let url = URL(string: webLink) {
      UIApplication.shared.open(url)
      return true
    }
    return false
  }

  /// Write invoice PDF into a stable temp file for Share / Files / WhatsApp attach.
  static func writePDF(data: Data, transactionId: Int) throws -> URL {
    let name = "invoice-\(transactionId).pdf"
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ark-invoices", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent(name)
    if FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
    try data.write(to: url, options: .atomic)
    return url
  }
}
