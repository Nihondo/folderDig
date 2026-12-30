// MARK: - ListingDateTextTests.swift

import XCTest

final class ListingDateTextTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute
        )))
    }

    private func text(_ date: Date, _ locale: String) throws -> String {
        ListingDateText.text(
            for: date, now: try self.date(2026, 12, 30, 9, 0), calendar: calendar, locale: Locale(identifier: locale)
        )
    }

    func testTodayShowsTheTime() throws {
        XCTAssertEqual(try text(date(2026, 12, 30, 0, 5), "ja_JP"), "0:05")
        XCTAssertTrue(try text(date(2026, 12, 30, 20, 7), "en_US").hasPrefix("8:07"))
        // Later than now, but still today.
        XCTAssertEqual(try text(date(2026, 12, 30, 23, 59), "ja_JP"), "23:59")
    }

    func testOtherDaysShowTheDate() throws {
        XCTAssertEqual(try text(date(2026, 12, 29, 23, 59), "ja_JP"), "2026/12/29")
        XCTAssertEqual(try text(date(2025, 3, 1, 12, 0), "ja_JP"), "2025/3/1")
        XCTAssertEqual(try text(date(2025, 3, 1, 12, 0), "en_US"), "3/1/2025")
    }
}
