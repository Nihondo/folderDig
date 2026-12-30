// MARK: - ListingDateText.swift
// The short text for an item's date in the popup menu: the time for today, the date otherwise.

import Foundation

public enum ListingDateText {
    public static func text(
        for date: Date,
        now: Date = .now,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let isToday = calendar.isDate(date, inSameDayAs: now)
        return date.formatted(Date.FormatStyle(
            date: isToday ? .omitted : .numeric,
            time: isToday ? .shortened : .omitted,
            locale: locale,
            calendar: calendar,
            timeZone: calendar.timeZone
        ))
    }
}
