//
//  VignetteLook.swift
//  模块：Configuration（集中配置，被 Features 层的页面模型与回应装配读取；StrokeEngine 不依赖它）
//
//  文件职责：回应边上的手绘小画（计划 V 组，2026-12-15，决策 99）的全部经验常量的唯一定义处：
//  多久才许再出一次、画多大、离字多远、清单里每条话题提示多长。
//
//  数值从哪来：**全部未经验证**。没有任何真人使用数据，这些是 2026-12-15 照用户的话（「不要每次都出现，只在话题
//  精准对上时出现」「小小地放在回复边上」）定的起点。验证办法写在每一项旁边。
//
import Foundation

nonisolated enum VignetteLook {
    /// 两次小画之间至少隔几轮回应（轮）。上一次画小画的那一轮算第 0 轮，第 3 轮起才许再出。
    /// 本次启动内计数，不落盘。**未经验证**：没有测量依据；用户真用一段时间后说「太多 / 太少」再调。
    static let minimumRoundsBetween = 3

    /// 小画方框的边长，以他这段字的字高为尺（倍）。1.6 个字高：比一个字大一点，看得出画的是什么，又不抢字。
    /// **未经验证**：看 previews 里的 C-reply-with-vignette.png 和真机定。
    static let sizeInGlyphs: Double = 1.6

    /// 小画方框离字块的间隙，以字高为尺（倍）。**未经验证**：看 previews 调。
    static let gapInGlyphs: Double = 0.4

    /// 小画的坐标在放进方框时加密到多密（方框边长的比例）。理由同 `PensieveLook.drawingSpacingRatio`：
    /// 手写的坐标很稀，加密后手抖与压感才像在画一道弧。两幅画的大小与用途不同，所以各自一个值。**未经验证**。
    static let drawingSpacingRatio: Double = 0.02

    /// `Vignettes.json` 里每条话题提示最多几个字（字）。它控制 prompt 成本：清单每项每轮都随 system prompt 发出去，
    /// 扩到 100 项时每项多一个字就是每轮多约 100 个字（见 `ReplyTagsPrompt` 文件头）。由 `VignetteTests` 守着。
    static let maxTopicHintCharacters = 16
}
