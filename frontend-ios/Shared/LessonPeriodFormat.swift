import Foundation

/// Formats `view_transaction_total.month`: `yy-minMonth-maxMonth` (e.g. 26-03-04 → Mar–Apr 2026).
enum LessonPeriodFormat {
  private static let months = [
    "", "Jan", "Feb", "Mar", "Apr", "May", "Jun",
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
  ]

  static func label(_ month: String?) -> String? {
    guard let month, !month.isEmpty else { return nil }
    let parts = month.split(separator: "-")
    guard parts.count == 3,
          let yy = Int(parts[0]),
          let lo = Int(parts[1]),
          let hi = Int(parts[2]),
          lo >= 1, lo <= 12, hi >= 1, hi <= 12
    else { return month }
    let year = 2000 + yy
    if lo == hi { return "\(months[lo]) \(year)" }
    return "\(months[lo])–\(months[hi]) \(year)"
  }
}
