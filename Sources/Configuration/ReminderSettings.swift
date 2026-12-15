//
//  ReminderSettings.swift
//  模块：Configuration（集中配置，被上层读取，不依赖 UI）
//
//  文件职责：「一天没写就提醒一次」这条本地通知用到的全部值——隔多久提醒、通知的标识、通知正文。
//  2026-12-15 上架就绪新建；用法见 `Features/Reminder/WritingReminder.swift`。
//
//  为什么只有正文、没有标题：标题留空时系统会显示 App 名，正文就是他留在纸上的一句话，不再多一层招呼。
//  正文跟随系统语言（`Localizable.xcstrings`），在这里用 `String(localized:)` 取好再交给通知。
//
import Foundation
nonisolated enum ReminderSettings {
    /// 最后一次写完一轮之后，隔多久提醒。单位：秒。
    ///
    /// 来源：用户 2026-12-15 原话「一天用户不上要提醒用户记录」，取 24 小时。
    /// 每写完一轮就把这条提醒往后推到「从现在起 24 小时」，所以只有真的一天没写才会响。
    static let idleInterval: TimeInterval = 24 * 60 * 60
    /// 这条提醒的通知标识。始终用同一个：新排的会替掉旧的，所以永远最多只有一条待发提醒。
    static let requestIdentifier = "writing-reminder"
    /// 通知正文（标题留空，系统显示 App 名）。
    static let body = String(localized: "一天没写了。纸还空着，等你写下一句。",
                             comment: "一天没写日记时的本地通知正文；标题留空，系统会显示 App 名")
}
