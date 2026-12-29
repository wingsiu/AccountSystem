import Foundation
import SQLKit
import Vapor

/// Audited company-bank receipt refs: `Ryymmxx` stored on `tbl_accDetails.ref_no`.
enum ReceiptRefAllocator {
  static let cutoffDate = "2026-04-01"

  /// Allocate next free `Ryymmxx` for the calendar month of `dateYYYYMMDD`.
  /// Pass `reserved` to avoid collisions within the same import batch (before rows are inserted).
  static func allocate(
    dateYYYYMMDD: String,
    db: SQLDatabase,
    reserved: inout Set<String>
  ) async throws -> String {
    let parts = dateYYYYMMDD.split(separator: "-")
    guard parts.count == 3,
          let year = Int(parts[0]),
          let month = Int(parts[1])
    else {
      throw Abort(.badRequest, reason: "Invalid date for receipt ref")
    }
    let yy = year % 100
    let prefix = String(format: "R%02d%02d", yy, month)

    struct MaxRow: Decodable { var m: String? }
    let maxSQL = """
      SELECT MAX(ref_no) AS m FROM tbl_accDetails
      WHERE ref_no LIKE '\(prefix)%'
      """
    let maxExisting = try await db.raw(SQLQueryString(maxSQL)).all(decoding: MaxRow.self).first?.m
    var nextSeq = 1
    if let maxExisting, maxExisting.count >= 7,
       let seq = Int(maxExisting.suffix(2)) {
      nextSeq = seq + 1
    }
    for r in reserved where r.hasPrefix(prefix) {
      if r.count >= 7, let seq = Int(r.suffix(2)), seq >= nextSeq {
        nextSeq = seq + 1
      }
    }

    for seq in nextSeq ... 99 {
      let candidate = String(format: "%@%02d", prefix, seq)
      if reserved.contains(candidate) { continue }
      struct Exists: Decodable { var id: Int? }
      let existsSQL = "SELECT id FROM tbl_accDetails WHERE ref_no = '\(candidate)' LIMIT 1"
      let ex = try await db.raw(SQLQueryString(existsSQL)).all(decoding: Exists.self)
      if ex.isEmpty {
        reserved.insert(candidate)
        return candidate
      }
    }
    throw Abort(.internalServerError, reason: "Could not allocate receipt ref for \(dateYYYYMMDD)")
  }

  /// Deposit / income line eligible for a new R from Apr 2026.
  static func shouldAllocate(
    date: Date?,
    refNo: String?,
    drAmount: Double?,
    type: Int?,
    typeDes: String?,
    accCode: Int?
  ) -> Bool {
    if let existing = refNo?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty {
      return false
    }
    guard let date, dateString(date) >= cutoffDate else { return false }

    let isDeposit =
      (drAmount ?? 0) > 0
      || type == 1
      || (typeDes?.trimmingCharacters(in: .whitespacesAndNewlines) == "入賬")
    guard isDeposit else { return false }

    // One R per bank income line: tuition income (4100) or unset code on an unsplit deposit.
    if let accCode, accCode != 4100 { return false }
    return true
  }

  static func dateString(_ date: Date) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
    let y = cal.component(.year, from: date)
    let m = cal.component(.month, from: date)
    let d = cal.component(.day, from: date)
    return String(format: "%04d-%02d-%02d", y, m, d)
  }
}

/// Company-bank expense refs: `yymm-xx` (e.g. `2604-01`) on withdrawal lines.
enum ExpenseRefAllocator {
  static let cutoffDate = ReceiptRefAllocator.cutoffDate

  /// Allocate next free `yymm-xx` for the calendar month of `dateYYYYMMDD`.
  static func allocate(
    dateYYYYMMDD: String,
    db: SQLDatabase,
    reserved: inout Set<String>
  ) async throws -> String {
    let parts = dateYYYYMMDD.split(separator: "-")
    guard parts.count == 3,
          let year = Int(parts[0]),
          let month = Int(parts[1])
    else {
      throw Abort(.badRequest, reason: "Invalid date for expense ref")
    }
    let yy = year % 100
    let prefix = String(format: "%02d%02d-", yy, month)

    struct MaxRow: Decodable { var m: String? }
    let maxSQL = """
      SELECT MAX(ref_no) AS m FROM tbl_accDetails
      WHERE ref_no LIKE '\(prefix)%'
        AND ref_no REGEXP '^[0-9]{4}-[0-9]{2}$'
      """
    let maxExisting = try await db.raw(SQLQueryString(maxSQL)).all(decoding: MaxRow.self).first?.m
    var nextSeq = 1
    if let maxExisting,
       let dash = maxExisting.lastIndex(of: "-"),
       let seq = Int(maxExisting[maxExisting.index(after: dash)...]) {
      nextSeq = seq + 1
    }
    for r in reserved where r.hasPrefix(prefix) {
      if let dash = r.lastIndex(of: "-"), let seq = Int(r[r.index(after: dash)...]), seq >= nextSeq {
        nextSeq = seq + 1
      }
    }

    for seq in nextSeq ... 99 {
      let candidate = String(format: "%@%02d", prefix, seq)
      if reserved.contains(candidate) { continue }
      struct Exists: Decodable { var id: Int? }
      let existsSQL = "SELECT id FROM tbl_accDetails WHERE ref_no = '\(candidate)' LIMIT 1"
      let ex = try await db.raw(SQLQueryString(existsSQL)).all(decoding: Exists.self)
      if ex.isEmpty {
        reserved.insert(candidate)
        return candidate
      }
    }
    throw Abort(.internalServerError, reason: "Could not allocate expense ref for \(dateYYYYMMDD)")
  }

  /// Withdrawal / expense line eligible for `yymm-xx` from Apr 2026.
  static func shouldAllocate(
    date: Date?,
    refNo: String?,
    crAmount: Double?,
    type: Int?,
    typeDes: String?
  ) -> Bool {
    if let existing = refNo?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty {
      return false
    }
    guard let date, ReceiptRefAllocator.dateString(date) >= cutoffDate else { return false }

    let isExpense =
      (crAmount ?? 0) > 0
      || type == -1
      || (typeDes?.trimmingCharacters(in: .whitespacesAndNewlines) == "扣賬")
    return isExpense
  }
}
