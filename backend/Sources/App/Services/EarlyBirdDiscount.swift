import Foundation
import SQLKit
import Vapor

/// Summer early-bird: $100 off invoices with Jul+Aug lessons and lesson count > 5.
enum EarlyBirdDiscount {
  static let amount: Double = 100
  static let remarks = "Early bird discount"

  struct ApplyResult: Content {
    var updated: Int
    var transactionIds: [Int]
    var amount: Double
    var remarks: String
    enum CodingKeys: String, CodingKey {
      case updated
      case transactionIds = "transaction_ids"
      case amount
      case remarks
    }
  }

  /// Jul+Aug lessons spanning both months, total lessons in those months > 5.
  static func isSummerEligibleSQL(transactionAlias: String = "t") -> String {
    """
    (
      SELECT COUNT(*)
      FROM transaction_lesson tl
      JOIN lesson_students ls ON ls.id = tl.lesson_stu_id
      JOIN lessons l ON l.id = ls.lesson_id
      WHERE tl.transaction_id = \(transactionAlias).id
        AND MONTH(l.date) IN (7, 8)
    ) > 5
    AND (
      SELECT COUNT(DISTINCT MONTH(l.date))
      FROM transaction_lesson tl
      JOIN lesson_students ls ON ls.id = tl.lesson_stu_id
      JOIN lessons l ON l.id = ls.lesson_id
      WHERE tl.transaction_id = \(transactionAlias).id
        AND MONTH(l.date) IN (7, 8)
    ) = 2
    """
  }

  static func julAugLessonCountSQL(transactionAlias: String = "t") -> String {
    """
    (
      SELECT COUNT(*)
      FROM transaction_lesson tl
      JOIN lesson_students ls ON ls.id = tl.lesson_stu_id
      JOIN lessons l ON l.id = ls.lesson_id
      WHERE tl.transaction_id = \(transactionAlias).id
        AND MONTH(l.date) IN (7, 8)
    )
    """
  }

  /// Sets minus / remarks / net on invoices. Overwrites existing minus.
  static func apply(
    transactionIds: [Int],
    amount: Double = amount,
    remarks: String = remarks,
    db: SQLDatabase
  ) async throws -> [Int] {
    guard !transactionIds.isEmpty else { return [] }
    guard amount > 0, amount < 1000 else {
      throw Abort(.badRequest, reason: "early bird amount must be between 0 and 1000")
    }
    let trimmed = remarks.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 100 else {
      throw Abort(.badRequest, reason: "remarks required (max 100 chars)")
    }
    let escaped = trimmed.replacingOccurrences(of: "'", with: "''")
    let idList = transactionIds.map(String.init).joined(separator: ",")

    let sql = """
      UPDATE transactions t
      LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
      SET t.minus = \(amount),
          t.remarks = '\(escaped)',
          t.net = GREATEST(0, CEIL(COALESCE(vtt.final_price, t.final_price, 0)) - \(amount)),
          t.updated_at = NOW()
      WHERE t.id IN (\(idList))
      """
    try await db.raw(SQLQueryString(sql)).run()

    struct Row: Decodable {
      var id: Int
    }
    let check = """
      SELECT id FROM transactions
      WHERE id IN (\(idList))
        AND ABS(COALESCE(minus, 0) - \(amount)) < 0.01
      """
    let rows = try await db.raw(SQLQueryString(check)).all(decoding: Row.self)
    return rows.map(\.id)
  }

  static func applyOne(
    transactionId: Int,
    amount: Double = amount,
    remarks: String = remarks,
    db: SQLDatabase
  ) async throws {
    _ = try await apply(transactionIds: [transactionId], amount: amount, remarks: remarks, db: db)
  }
}
