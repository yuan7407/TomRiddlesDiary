//
//  ReadingReply.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：把模型按七行写回来的话拆开（计划 R3，网页原型 RULES 的输出格式，加上 K2 的称呼）：
//      读到：<他认出你写了什么>
//      语气：<静 / 轻 / 重 / 暖>
//      回应：<写在纸上的话>
//      关照：<是 / 否>
//      称呼：<你在这一句里告诉他怎么叫你；没有写 无>
//      说出名字：<他在这句回应里说出了自己是谁时写 是，否则写 否>
//      问你是谁：<你这一句在问他是谁、叫什么、要他介绍自己时写 是，否则写 否>
//      主题：<从冥想盆的主题清单里选一个；都不贴近写 其他>（计划 Q1，2026-12-15，提示段在 `ReplyTagsPrompt`）
//      小画：<只在话题精准对上时从小画清单里选一个标签；默认 无>（计划 V2，2026-12-15，决策 99）
//
//  「小画」只解析出模型写的词；在不在清单里、这一轮画不画，由 `VignetteGate` 决定（危机轮次、清单外、限频）。
//  **标签绝不能写上纸**：所以它也是认得的键；模型不守格式、整段退回当回应时，以「主题」「小画」开头的行也要删掉。
//
//  第六行是 2026-11-19 加的：他报过名字以后，开场提示里的「？」要换成「汤姆·里德尔」并一直保持，
//  App 得知道「他哪一句报了名字」。让模型自己报，而不是本地在回应里找名字：他被叫「汤姆」时
//  也会提到这个名字（「别叫我汤姆」），那不是在介绍自己，本地查字面会误判；模型知道自己这句在做什么。
//  模型漏了这一行就当没报（提示还是「？」，下次他再说名字时再记），不猜。
//
//  第七行是 2026-11-19 同日加的：用户要「多一轮神秘感」——第一次被问「你是谁」他不报名字，第二次才报。
//  App 得记下「你问过他一次」（存进加密记忆），下一次请求才能告诉他「这是第二次」。
//  同样让模型自己标：「你是谁」「介绍下你自己」「你叫什么」「who are you」说法太多，本地查字面会漏；
//  漏了这一行就当没问（下次再问还算第一次，他多神秘一轮），不猜。
//
//  「主题」只用来给冥想盆分组，必须正好是 `PensieveLook.topics` 之一，否则当作没给（归「其他」）。
//  它必须是一个认得的键：不然模型把它写在「回应」后面时，会被当成回应的续行写上纸。
//
//  为什么要四行而不是只要一句回应：只有「回应」会写上纸；「读到」印在页脚，让你看见他读到了什么
//  （读错了你一眼就知道是识别的问题，而不是他答非所问）；「语气」改变他下笔的快慢轻重（P9）；
//  「关照」决定要不要在纸外弹出求助条（决策 67）。
//
//  解析宽松，失败不静默：模型偶尔不守格式（多一行、少一行、用了半角冒号）。
//  找不到「回应」那一行时，退回把整段当作回应——并且如实标记 `followedFormat = false`，
//  调用方打日志；不编一个「读到」顶上。
//

import Foundation

nonisolated struct ReadingReply: Equatable, Sendable {
    let heard: String?
    let mood: String?
    let said: String
    let needsCare: Bool
    /// 你在这一句里告诉他的称呼（K2）。「无」或没给这一行时为 nil。
    let name: String?
    /// 他在这句回应里说出了自己是谁（「说出名字：是」）。没给这一行时为 false。
    let revealedIdentity: Bool
    /// 你这一句在问他是谁（「问你是谁：是」）。没给这一行时为 false。
    let askedIdentity: Bool
    /// 这一轮的大概主题（冥想盆分组用）。清单外、「其他」或没给这一行时为 nil。
    let topic: String?
    /// 模型选的小画标签（V2）。「无」或没给这一行时为 nil；清单外的词原样留着，由 `VignetteGate` 判掉。
    var vignette: String? = nil
    /// 模型有没有按格式回。false 时 `said` 是整段原文。
    let followedFormat: Bool

    /// 四种语气（原型 MOODS 的键）。模型给了别的字就当没给。
    static let moods: Set<String> = ["静", "轻", "重", "暖"]
    /// 「称呼」那一行里表示「没说」的写法。
    static let noName: Set<String> = ["无", "没有", "不知道", "none", "None", "-", "—"]

    static func parse(_ raw: String) -> ReadingReply {
        var fields: [String: String] = [:]
        var current: String?
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let (key, value) = field(in: trimmed) {
                fields[key] = value
                current = key
            } else if let key = current, key == "回应", !trimmed.isEmpty {
                // 回应可能写成两行：接在后面，换行保留（他写字时会按意思换行）。
                fields[key, default: ""] += "\n" + trimmed
            }
        }
        guard let said = fields["回应"]?.trimmingCharacters(in: .whitespacesAndNewlines), !said.isEmpty else {
            return ReadingReply(heard: nil, mood: nil, said: withoutTagLines(raw),
                                needsCare: false, name: nil, revealedIdentity: false, askedIdentity: false,
                                topic: nil, followedFormat: false)
        }
        let heard = fields["读到"].flatMap { $0.isEmpty ? nil : $0 }
        let mood = fields["语气"].flatMap { value in moods.first { value.contains($0) } }
        let care = fields["关照"].map { $0.hasPrefix("是") } ?? false
        let name = fields["称呼"].flatMap { value in value.isEmpty || noName.contains(value) ? nil : value }
        let revealed = fields["说出名字"].map { $0.hasPrefix("是") } ?? false
        let asked = fields["问你是谁"].map { $0.hasPrefix("是") } ?? false
        let topic = fields["主题"].flatMap(Self.topic(in:))
        let vignette = fields["小画"].map(Self.cleaned).flatMap { $0.isEmpty || noName.contains($0) ? nil : $0 }
        return ReadingReply(heard: heard, mood: mood, said: said, needsCare: care, name: name,
                            revealedIdentity: revealed, askedIdentity: asked, topic: topic, vignette: vignette,
                            followedFormat: true)
    }

    /// 只给 App 自己用的标签行（主题、小画）。不守格式退回整段时要从回应里删掉它们，标签绝不上纸。
    private static let tagKeys = ["主题", "小画"]

    /// 整段原文去掉以标签键开头的行。按「开头」而不是「键 + 冒号」判断：宁可错删一行以「主题」开头的话，
    /// 也不让「小画：雨」被他一笔一笔写在纸上。
    private static func withoutTagLines(_ raw: String) -> String {
        raw.components(separatedBy: .newlines)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !tagKeys.contains { trimmed.hasPrefix($0) }
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 「主题」那一行：去掉首尾空白与句末标点后必须正好是清单里的一个。模型偶尔写「天气。」或「 天气 」，照认；
    /// 写了清单外的词（「下雨」）不认——分组要稳定，不能让模型自己造出新的一节。
    private static func topic(in value: String) -> String? {
        let cleaned = cleaned(value)
        return PensieveLook.topics.contains(cleaned) ? cleaned : nil
    }

    /// 标签行的值去掉首尾空白与句末标点（模型偶尔写「天气。」「雨 」）。主题与小画共用。
    private static func cleaned(_ value: String) -> String {
        let ending = InteractionSettings.sentenceEndingMarks.union(InteractionSettings.closingMarks)
            .union(["，", ",", "、", "；", ";"])
        var cleaned = value.trimmingCharacters(in: .whitespaces)
        while let last = cleaned.last, ending.contains(last) { cleaned.removeLast() }
        return cleaned.trimmingCharacters(in: .whitespaces)
    }

    private static let keys = ["读到", "语气", "回应", "关照", "称呼", "说出名字", "问你是谁", "主题", "小画"]

    /// 「读到：xxx」或「读到:xxx」→ ("读到", "xxx")。
    private static func field(in line: String) -> (String, String)? {
        for key in keys where line.hasPrefix(key) {
            let rest = line.dropFirst(key.count).drop { $0 == " " }
            guard let colon = rest.first, colon == "：" || colon == ":" else { continue }
            return (key, rest.dropFirst().trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}
