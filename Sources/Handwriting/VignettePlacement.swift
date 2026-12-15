//
//  VignettePlacement.swift
//  模块：Handwriting（纯逻辑：只依赖 Foundation / CoreGraphics）
//
//  文件职责：回应边上的小画放在哪（计划 V3，2026-12-15，决策 99）——给定他这段字的字块，找一个不压字的小方框。
//
//  ── 顺序：字块下方靠右 → 下方靠左 → 字块右边 ──
//  小画是写完这段话之后顺手画的，所以先挨着最后一行的下面；靠右是因为他写字的行往右上走，右下角最像「落款」的位置。
//  下面放不下（贴着栏底、或者下面有你的字）再试左下，最后试右边。都放不下就返回 nil：不画，回应照写——这不是失败。
//
//  ── 为什么字块用几何判断，而不是标进占用图再查 ──
//  占用图是粗格子（半个参考字高一格）并且查询时还要再撑开一道行距空隙（`PageInkMap.Resolution`），
//  把字块标进去再查，离字一格加一道空隙之内（约 40 点）的方框全会判成「压字」，比小画与字之间想留的间隙远得多，
//  于是下方几乎永远放不下。字块本来就是一个已知的矩形，方框按间隙摆在它外面，和它不相交是构造出来的、精确的；
//  占用图只用来回答「这里有没有别的墨」（你写的字、他之前写的话），那正是它擅长的。
//
import Foundation

nonisolated enum VignettePlacement {
    /// 找一个放小画的方框。
    ///
    /// - Parameters:
    ///   - block: 他这段字的外框（页面点）。
    ///   - column: 他写字的那一栏。方框必须整个在栏内。
    ///   - side: 方框边长（页面点），必须为正。
    ///   - gap: 方框离字块的间隙（页面点）。
    ///   - inkMap: 占用图，标着页面上**别的**墨（不含这段字本身）。方框必须 `isFree`。
    /// - Returns: 第一个放得下的方框；都放不下为 nil。
    static func box(
        beside block: PageRegion, in column: PageRegion, side: Double, gap: Double, on inkMap: PageInkMap
    ) -> PageRegion? {
        precondition(side > 0, "Vignette side must be positive")
        let candidates = [
            PageRegion(left: block.right - side, top: block.bottom + gap, width: side, height: side),
            PageRegion(left: block.left, top: block.bottom + gap, width: side, height: side),
            PageRegion(left: block.right + gap, top: block.bottom - side, width: side, height: side),
        ]
        return candidates.first { box in
            box.isContained(in: column) && !box.intersects(block) && inkMap.isFree(box)
        }
    }
}
