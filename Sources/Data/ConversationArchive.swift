//
//  ConversationArchive.swift
//  模块：Data（只依赖 Foundation）
//
//  文件职责：冥想盆的对话历史——每一轮你写了（或画了）什么、他回了什么、什么时候、大概什么主题（计划 Q1，2026-12-15）。
//  纯数据，可测；加密落盘由 `MemoryVault` 做，界面层的那一份在 `SoulArchive`。
//
//  ── 为什么要另存一份，而不是翻 `DiaryMemory` ──
//  `DiaryMemory` 只留称呼、约 200 字的「记得的事」和最近几轮原文，旧的轮次压进「记得的事」后就从里面拿掉了
//  （`DiaryMemory.folded`）；日记页本身也不落盘。所以冥想盆要翻全对话，必须每一轮另记一条。
//  和记忆压缩的关系：压缩只动 `DiaryMemory.turns`，这里一条不删。历史**从不发给模型**（不进 `OracleRequest`）。
//
//  ── 本版之前的对话 ──
//  它们没有时间戳也没有主题，不补进来（不编时间）；它们仍以「记得的事」的样子出现在冥想盆第一页。
//
//  ── 怎么分组（翻看界面的顺序）──
//  按主题分节；主题不在清单里或没有主题的归「其他」。节按「最近一轮的时间」新→旧排（最近聊过的主题在前），
//  节内按天分组，天与轮都旧→新排（读起来是一段往下走的故事）。
//
import Foundation

/// 历史里的一轮。
nonisolated struct ArchivedTurn: Codable, Equatable, Sendable {
    /// 你这一轮交出去的是什么。
    enum Kind: String, Codable, Sendable {
        /// 写的字：`you` 是他读到的原文。
        case wrote
        /// 画的画：`you` 是他对画的一句描述。
        case drew
        /// 他看不清：`you` 为空。
        case unclear
    }

    let date: Date
    let kind: Kind
    let you: String
    let him: String
    /// 模型这一轮给的主题（`ReadingReply.topic`）。nil = 没给、或不在清单里。
    let topic: String?
}

nonisolated extension ArchivedTurn {
    /// 按「读到」那一行分好的类记一轮：字记原文，画记描述，看不清（或模型没给「读到」）记成 `unclear`。
    init(date: Date, heard: HeardOnPage?, him: String, topic: String?) {
        switch heard {
        case .words(let text): self.init(date: date, kind: .wrote, you: text, him: him, topic: topic)
        case .drawing(let description): self.init(date: date, kind: .drew, you: description, him: him, topic: topic)
        case .illegible, nil: self.init(date: date, kind: .unclear, you: "", him: him, topic: topic)
        }
    }
}

/// 同一天里同一主题的那几轮。
nonisolated struct ArchiveDay: Equatable, Sendable {
    /// 这一天的零点（按分组时给的日历）。
    let day: Date
    let turns: [ArchivedTurn]
}

/// 一个主题下的全部对话，按天分好。
nonisolated struct ArchiveSection: Equatable, Sendable {
    let topic: String
    let days: [ArchiveDay]
}

nonisolated struct ConversationArchive: Codable, Equatable, Sendable {
    /// 全部轮次，按记下的先后（旧的在前）。
    private(set) var turns: [ArchivedTurn] = []

    mutating func append(_ turn: ArchivedTurn) {
        turns.append(turn)
    }

    /// 按主题与时间分组（顺序见文件头）。
    /// - Parameters:
    ///   - topics: 认得的主题清单；不在里面的（含 nil）归 `fallback`。
    ///   - calendar: 按哪个日历切「天」。传进来而不是用 `.current`，测试才能固定时区。
    func sections(topics: [String], fallback: String, calendar: Calendar) -> [ArchiveSection] {
        let known = Set(topics)
        var byTopic: [String: [ArchivedTurn]] = [:]
        for turn in turns {
            let topic = turn.topic.flatMap { known.contains($0) ? $0 : nil } ?? fallback
            byTopic[topic, default: []].append(turn)
        }
        let sections = byTopic.map { topic, turns -> (latest: Date, section: ArchiveSection) in
            let ordered = turns.sorted { $0.date < $1.date }
            var days: [ArchiveDay] = []
            for turn in ordered {
                let day = calendar.startOfDay(for: turn.date)
                if let last = days.last, last.day == day {
                    days[days.count - 1] = ArchiveDay(day: day, turns: last.turns + [turn])
                } else {
                    days.append(ArchiveDay(day: day, turns: [turn]))
                }
            }
            return (ordered.last?.date ?? .distantPast, ArchiveSection(topic: topic, days: days))
        }
        // 最近一轮一样新时按主题名排，结果稳定（字典的遍历顺序不固定）。
        return sections
            .sorted { $0.latest != $1.latest ? $0.latest > $1.latest : $0.section.topic < $1.section.topic }
            .map(\.section)
    }
}
