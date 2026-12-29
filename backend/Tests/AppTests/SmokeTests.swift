import XCTest
@testable import App

final class SmokeTests: XCTestCase {
    func testPlaceholder() {
        XCTAssertTrue(true)
    }

    func testLessonPeriodIncludesMonthSQLMatchesLessonDates() {
        let sql = InvoiceSendController.lessonPeriodIncludesMonthSQL(month: 1, year: 2027)
        XCTAssertTrue(sql.contains("YEAR(l.date) = 2027"))
        XCTAssertTrue(sql.contains("MONTH(l.date) = 1"))
        XCTAssertTrue(sql.contains("transaction_lesson"))
        XCTAssertFalse(sql.contains("vtt.month"))
        XCTAssertFalse(sql.contains("SUBSTRING_INDEX"))
    }
}
