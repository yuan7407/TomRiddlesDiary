//
//  HeardOnPage.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：把七行回答里「读到」那一行分成三种：他写的字、他画的画、看不清（计划 R4，2026-12-15）。
//
//  ── 为什么要分 ──
//  原来「读到」只当成字：图里是一团云在下雨，readingProtocol 规定认不出就写「看不清」，
//  于是他回「这一页我看不出字」，页脚印「他读到的是：『看不清』」。模型其实看见了画。
//  现在约定：是画就写「画：<一句描述>」，「看不清」只留给真看不清的字。这里是两种写法的唯一定义处，
//  prompt（`SoulSystemPrompt.readingProtocol`）用这里的常量插值，解析也只认这里的常量，两边不会对不上。
//
//  ── 画的那一轮怎么记进记忆（K9，决策 97 一行里写明）──
//  三种做法比过：
//  · 记成「（画了：一朵云在下雨）」（采用）：下一轮他接得上「你上次画的云」；压记忆时模型能写成「他画了…」
//    （`MemoryPrompt` 有一条说明）；`OracleTurn` 存储格式不变，老记忆文件照读。代价是多发几个字。
//  · 画的那轮不记：最简单，但他忘了你画过东西，下一轮接不上。
//  · 给 `OracleTurn` 加字段：结构最清楚，但改加密文件格式，且并行分支可能也在动 `DiaryMemory`。
//  「看不清」那一轮不记：那不是你写的话，记了以后每一轮都会当成「他写：看不清」发给模型。
//
//  这两个词是模型与解析之间的协议字符串，不是经验常量，所以不放 Configuration。
//
import Foundation

/// 他从这一轮的图里读到了什么。
nonisolated enum HeardOnPage: Equatable, Sendable {
    /// 他写的字（照抄的原文）。
    case words(String)
    /// 他画的画（模型的一句描述，不含前缀）。
    case drawing(String)
    /// 字看不清。
    case illegible

    /// 「读到」一行里表示画的前缀。全角冒号是写进 prompt 的写法；解析时半角也认（模型偶尔用半角）。
    static let drawingPrefix = "画："
    /// 「读到」一行里表示看不清的那个词。
    static let illegibleWord = "看不清"
    private static let drawingPrefixes = [drawingPrefix, "画:"]
    /// 画的那一轮记进记忆时写成的样子。prompt 里说明这种写法时也用它（传「…」）。
    static func remembered(drawing description: String) -> String { "（画了：\(description)）" }

    /// 按「读到」那一行解析。nil 或空 → nil（模型没给这一行）。
    /// 「画：」后面什么都没写时当作字照抄，不编一个描述。
    init?(heard: String?) {
        guard let heard = heard?.trimmingCharacters(in: .whitespacesAndNewlines), !heard.isEmpty else { return nil }
        if let prefix = Self.drawingPrefixes.first(where: { heard.hasPrefix($0) }) {
            let description = heard.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            self = description.isEmpty ? .words(heard) : .drawing(description)
        } else if heard == Self.illegibleWord {
            self = .illegible
        } else {
            self = .words(heard)
        }
    }

    /// 记进记忆（`OracleTurn.you`）的那一句。nil = 这一轮不记（理由见文件头 K9）。
    var forMemory: String? {
        switch self {
        case .words(let text): text
        case .drawing(let description): Self.remembered(drawing: description)
        case .illegible: nil
        }
    }
}

nonisolated extension OracleReply {
    /// 「读到」那一行分好类的样子。
    var heardOnPage: HeardOnPage? { HeardOnPage(heard: heard) }
}
