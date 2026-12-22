//
//  PageNumerals.swift
//  模块：Spread（「对开」的纯逻辑层，只依赖 Foundation）
//
//  文件职责：页眉日期与页码按界面语言写成中文或英文（2026-12-22 用户定，取代原先「一律中文数字」）。
//  中文的写法在 `ChineseNumerals`，这里只加英文那一套，并把「用哪一套」收在一处。
//
//  英文日期写成「Tuesday, 17 November」：月份用单词，日在前在后都不会看错；日在前是英式写法，合这本日记的来历。
//  为什么不用 `DateFormatter`：它的写法随地区变（逗号、顺序），而页眉的宽度是按固定几种样子量过的；
//  月份和星期就这几个词，写死反而每台手机都一样。
//
import Foundation

nonisolated enum PageNumerals {
    private static let months = ["January", "February", "March", "April", "May", "June", "July",
                                 "August", "September", "October", "November", "December"]
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// 页眉日期。
    /// - Parameter weekday: 公历星期，1 = 星期日 … 7 = 星期六（`Calendar` 的约定）。
    static func dateLine(month: Int, day: Int, weekday: Int, chinese: Bool) -> String {
        guard !chinese else { return ChineseNumerals.dateLine(month: month, day: day, weekday: weekday) }
        // 越界照实写出数字或问号，不编一个月份（同 `ChineseNumerals`）。
        let monthName = (1 ... 12).contains(month) ? months[month - 1] : String(month)
        let weekdayName = (1 ... 7).contains(weekday) ? weekdays[weekday - 1] : "?"
        return "\(weekdayName), \(day) \(monthName)"
    }

    /// 页码：中文逐位写（一二），英文写阿拉伯数字（12）。
    static func folio(_ value: Int, chinese: Bool) -> String {
        chinese ? ChineseNumerals.folio(value) : String(value)
    }
}
