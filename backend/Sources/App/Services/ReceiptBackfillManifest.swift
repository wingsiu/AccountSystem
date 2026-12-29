import Foundation
import Vapor

/// Keeps Desktop backfill `manifest.json` in sync with stored receipt photos.
enum ReceiptBackfillManifest {
  static var folder: URL {
    if let env = Environment.get("RECEIPT_BACKFILL_DIR"), !env.isEmpty {
      return URL(fileURLWithPath: env, isDirectory: true)
    }
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return URL(fileURLWithPath: "\(home)/Desktop/receipt-backfill-2026-04", isDirectory: true)
  }

  static var manifestURL: URL {
    folder.appendingPathComponent("manifest.json")
  }

  /// Invoice ids that currently have a receipt photo on disk.
  static func linkedPhotoTransactionIds() -> Set<Int> {
    let dir = ReceiptPhotoStore.directory()
    guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else {
      return []
    }
    var ids = Set<Int>()
    for name in files {
      guard let hash = name.range(of: "#"),
            let dot = name.range(of: ".", options: .backwards),
            hash.upperBound < dot.lowerBound,
            let tid = Int(name[hash.upperBound..<dot.lowerBound]) else { continue }
      ids.insert(tid)
    }
    return ids
  }

  private static func confirmedIds(from item: [String: Any]) -> [Int] {
    var ids: [Int] = []
    if let one = item["confirmed_transaction_id"] as? Int {
      ids.append(one)
    } else if let one = item["confirmed_transaction_id"] as? NSNumber {
      ids.append(one.intValue)
    }
    if let arr = item["confirmed_transaction_ids"] as? [Int] {
      ids.append(contentsOf: arr)
    } else if let arr = item["confirmed_transaction_ids"] as? [NSNumber] {
      ids.append(contentsOf: arr.map(\.intValue))
    }
    var seen = Set<Int>()
    return ids.filter { seen.insert($0).inserted }
  }

  /// Clear `done` on backfill items whose confirmed invoice(s) no longer have a photo.
  /// Also ensure each invoice id is claimed by at most one backfill file.
  @discardableResult
  static func syncDoneWithPhotos() throws -> Int {
    let url = manifestURL
    guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
    guard var root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
          var items = root["items"] as? [[String: Any]] else { return 0 }

    let linked = linkedPhotoTransactionIds()
    var changed = 0

    // First pass: drop confirmed ids that no longer have a photo on disk.
    for i in items.indices {
      let done = (items[i]["done"] as? Bool) == true || (items[i]["status"] as? String) == "done"
      guard done else { continue }
      let ids = confirmedIds(from: items[i])
      let still = ids.filter { linked.contains($0) }
      if still.isEmpty {
        items[i]["done"] = false
        items[i]["status"] = "review"
        items[i]["confirmed_transaction_id"] = NSNull()
        items[i]["confirmed_transaction_ids"] = NSNull()
        changed += 1
      } else if still.count != ids.count {
        items[i]["confirmed_transaction_ids"] = still
        items[i]["confirmed_transaction_id"] = still[0]
        changed += 1
      }
    }

    // Second pass: one invoice → one backfill file (keep last claimant).
    var ownerByTid: [Int: Int] = [:]
    for i in items.indices {
      let done = (items[i]["done"] as? Bool) == true || (items[i]["status"] as? String) == "done"
      guard done else { continue }
      for tid in confirmedIds(from: items[i]) {
        ownerByTid[tid] = i
      }
    }
    for i in items.indices {
      let done = (items[i]["done"] as? Bool) == true || (items[i]["status"] as? String) == "done"
      guard done else { continue }
      let ids = confirmedIds(from: items[i])
      let kept = ids.filter { ownerByTid[$0] == i }
      if kept.count == ids.count { continue }
      changed += 1
      if kept.isEmpty {
        items[i]["done"] = false
        items[i]["status"] = "review"
        items[i]["confirmed_transaction_id"] = NSNull()
        items[i]["confirmed_transaction_ids"] = NSNull()
      } else {
        items[i]["confirmed_transaction_ids"] = kept
        items[i]["confirmed_transaction_id"] = kept[0]
      }
    }

    guard changed > 0 else { return 0 }
    root["items"] = items
    let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    try out.write(to: url, options: .atomic)
    return changed
  }

  /// True if some *other* backfill file already claims this invoice.
  static func otherFileClaims(transactionId: Int, excludingFile: String) -> String? {
    let url = manifestURL
    guard FileManager.default.fileExists(atPath: url.path),
          let root = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
          let items = root["items"] as? [[String: Any]] else { return nil }
    for item in items {
      guard let file = item["file"] as? String, file != excludingFile else { continue }
      let done = (item["done"] as? Bool) == true || (item["status"] as? String) == "done"
      guard done, confirmedIds(from: item).contains(transactionId) else { continue }
      return file
    }
    return nil
  }

  /// Mark `file` done for `transactionIds`, and remove those ids from every other item.
  static func markDoneExclusive(file: String, transactionIds: [Int]) throws {
    let url = manifestURL
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    guard var root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
          var items = root["items"] as? [[String: Any]] else { return }
    let claim = Set(transactionIds)
    for i in items.indices {
      let name = items[i]["file"] as? String
      if name == file {
        items[i]["done"] = true
        items[i]["confirmed_transaction_id"] = transactionIds.first
        items[i]["confirmed_transaction_ids"] = transactionIds
        items[i]["status"] = "done"
        continue
      }
      let done = (items[i]["done"] as? Bool) == true || (items[i]["status"] as? String) == "done"
      guard done else { continue }
      var ids = confirmedIds(from: items[i])
      let before = ids.count
      ids.removeAll { claim.contains($0) }
      guard ids.count != before else { continue }
      if ids.isEmpty {
        items[i]["done"] = false
        items[i]["status"] = "review"
        items[i]["confirmed_transaction_id"] = NSNull()
        items[i]["confirmed_transaction_ids"] = NSNull()
      } else {
        items[i]["confirmed_transaction_ids"] = ids
        items[i]["confirmed_transaction_id"] = ids[0]
      }
    }
    root["items"] = items
    let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    try out.write(to: url, options: .atomic)
  }

  /// After Payments deletes a receipt photo, un-done matching backfill rows.
  @discardableResult
  static func unlinkTransaction(_ transactionId: Int) throws -> Int {
    let url = manifestURL
    guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
    guard var root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
          var items = root["items"] as? [[String: Any]] else { return 0 }

    var changed = 0
    for i in items.indices {
      let done = (items[i]["done"] as? Bool) == true || (items[i]["status"] as? String) == "done"
      guard done else { continue }
      var ids = confirmedIds(from: items[i])
      guard ids.contains(transactionId) else { continue }
      ids.removeAll { $0 == transactionId }
      if ids.isEmpty {
        items[i]["done"] = false
        items[i]["status"] = "review"
        items[i]["confirmed_transaction_id"] = NSNull()
        items[i]["confirmed_transaction_ids"] = NSNull()
      } else {
        items[i]["confirmed_transaction_ids"] = ids
        items[i]["confirmed_transaction_id"] = ids[0]
      }
      changed += 1
    }
    guard changed > 0 else { return 0 }
    root["items"] = items
    let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    try out.write(to: url, options: .atomic)
    return changed
  }
}
