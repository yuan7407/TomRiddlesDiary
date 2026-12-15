//
//  VignetteGate.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：模型给了一个小画标签之后，本地再决定这一轮到底画不画（计划 V2，2026-12-15，决策 99）。
//
//  ── 为什么模型选了还要本地再管一道 ──
//  用户的要求是「不要每次都出现，只在话题精准对上时出现」，以及危机轮次一律不出。这三条都不能只交给 prompt：
//  · 危机轮次（「关照：是」）画一朵小云或一根魔杖是轻慢，后果比少画一次严重得多，所以本地硬拦，不靠模型自觉；
//  · 模型偶尔会写清单外的词（「下雨」「伞」），那没有笔画可画，按「无」处理，不猜最接近的那个；
//  · 模型不知道上一次画小画是几轮之前（每轮请求只带有限上下文），限频只能在本地做。
//
import Foundation

nonisolated enum VignetteGate {
    /// 这一轮画哪个小画；nil = 不画。
    ///
    /// - Parameters:
    ///   - label: 模型在「小画：」那一行写的标签（`ReadingReply.vignette`）。nil = 没给或写了「无」。
    ///   - needsCare: 这一轮是不是危机轮次（「关照：是」）。是就一律不画。
    ///   - known: 清单里有笔画的标签。清单外的一律不画。
    ///   - roundsSinceLast: 这一轮离上一次画小画那一轮隔了几轮（相邻两轮为 1）；nil = 本次启动还没画过。
    ///   - minimumRoundsBetween: 至少隔几轮（`VignetteLook.minimumRoundsBetween`）。
    static func decide(
        label: String?, needsCare: Bool, known: Set<String>, roundsSinceLast: Int?, minimumRoundsBetween: Int
    ) -> String? {
        guard !needsCare else { return nil }
        guard let label, known.contains(label) else { return nil }
        if let since = roundsSinceLast, since < minimumRoundsBetween { return nil }
        return label
    }
}
