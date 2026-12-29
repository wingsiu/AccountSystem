import Foundation
import Vapor

enum ReceiptPhotoStore {
  private static var indexByTid: [Int: URL] = [:]
  private static var indexLoaded = false

  static func directory() -> URL {
    let path = Environment.get("RECEIPT_PHOTOS_DIR")
      ?? "\(FileManager.default.currentDirectoryPath)/data/receipt-photos"
    return URL(fileURLWithPath: path, isDirectory: true)
  }

  static func ensureDirectory() throws {
    let dir = directory()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  }

  /// Canonical name: `yyyy-mm-dd#invoiceNo.ext`
  static func fileName(payDate: String, transactionId: Int, ext: String) -> String {
    let safeExt = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    let e = safeExt.isEmpty ? "jpg" : safeExt
    return "\(payDate)#\(transactionId).\(e)"
  }

  static func path(payDate: String, transactionId: Int, ext: String) -> URL {
    directory().appendingPathComponent(fileName(payDate: payDate, transactionId: transactionId, ext: ext))
  }

  static func invalidateIndex() {
    indexByTid = [:]
    indexLoaded = false
  }

  private static func loadIndex() {
    indexByTid = [:]
    let dir = directory()
    guard let files = try? FileManager.default.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: nil
    ) else {
      indexLoaded = true
      return
    }
    for file in files {
      let name = file.lastPathComponent
      guard let hash = name.firstIndex(of: "#") else { continue }
      let afterHash = name[name.index(after: hash)...]
      guard let dot = afterHash.firstIndex(of: ".") else { continue }
      guard let tid = Int(afterHash[..<dot]) else { continue }
      // Prefer lexicographically last variant (same rule as before).
      if let existing = indexByTid[tid] {
        if existing.lastPathComponent < name {
          indexByTid[tid] = file
        }
      } else {
        indexByTid[tid] = file
      }
    }
    indexLoaded = true
  }

  /// Find any stored photo for this invoice (any extension / date prefix).
  static func findExisting(transactionId: Int) -> URL? {
    if !indexLoaded { loadIndex() }
    return indexByTid[transactionId]
  }

  static func hasPhoto(transactionId: Int) -> Bool {
    findExisting(transactionId: transactionId) != nil
  }

  static func indexedPhotoCount() -> Int {
    if !indexLoaded { loadIndex() }
    return indexByTid.count
  }

  @discardableResult
  static func delete(transactionId: Int) throws -> Bool {
    guard let existing = findExisting(transactionId: transactionId) else { return false }
    try FileManager.default.removeItem(at: existing)
    invalidateIndex()
    // Remove any leftover variants with same invoice id
    loadIndex()
    while let extra = findExisting(transactionId: transactionId) {
      try? FileManager.default.removeItem(at: extra)
      invalidateIndex()
      loadIndex()
    }
    return true
  }

  static func save(data: Data, payDate: String, transactionId: Int, ext: String) throws -> String {
    try ensureDirectory()
    // Remove older variants for this invoice
    if let existing = findExisting(transactionId: transactionId) {
      try? FileManager.default.removeItem(at: existing)
      invalidateIndex()
    }
    let dest = path(payDate: payDate, transactionId: transactionId, ext: ext)
    try data.write(to: dest, options: .atomic)
    invalidateIndex()
    return dest.lastPathComponent
  }

  static func extensionFor(contentType: String?, filename: String?) -> String {
    if let filename, let dot = filename.lastIndex(of: ".") {
      let e = String(filename[filename.index(after: dot)...]).lowercased()
      if ["jpg", "jpeg", "png", "gif", "webp", "heic", "pdf"].contains(e) {
        return e == "jpeg" ? "jpg" : e
      }
    }
    switch contentType?.lowercased() {
    case "image/png": return "png"
    case "image/gif": return "gif"
    case "image/webp": return "webp"
    case "image/heic", "image/heif": return "heic"
    case "application/pdf": return "pdf"
    default: return "jpg"
    }
  }
}
