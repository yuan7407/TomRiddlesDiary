//
//  PensieveEraseConfirm.swift
//  模块：Features/Pensieve（冥想盆，计划 Q4「删除全部日记」，2026-12-15）
//
//  文件职责：删除全部日记的第二步确认。第一步是在冥想盆最后一页点「删除全部日记」，只会翻到这一页。
//  这一页用印刷体写明会删掉什么、删了不能恢复；确认方式是**按住他手写的「全部删掉」约 2 秒**——
//  按住时墨沿着字下面画出一道线，线满才删，中途松手就取消，线退回去。
//
//  为什么是按住而不是再点一下或系统弹窗（待决点 D，推荐方案）：两步之后仍然一点就删，误触的风险还在；
//  系统弹窗出戏；让人手写「删除」要识别手写，断网时就删不了。按住、看着墨线长满，和本子的手感一致，中途松手就救得回来。
//  时长在 `PensieveLook.eraseHoldDuration`（未经验证）。
//
//  2026-12-16 修（converge 评审 blocker）：按住手势原先挂在整张确认页上，按住「不删了」或手指停在说明文字上 2 秒
//  也会删掉全部日记，和页上「按住上面这几个字」对不上。现在手势只挂在「全部删掉」那块字（四周加 `tapPaddingInGlyphs`
//  的余量，和「不删了」的点击区同一个余量）上，别处按多久都不删。预览测试把按住区染色渲染出来，并断言它只占页面一小块。
//
import SwiftUI

/// 确认页：按住进度的状态在这里；手势由 `PensieveEraseSheet` 只挂在「全部删掉」那几个字上。
struct PensieveEraseConfirm: View {
    let spread: SpreadGeometry
    /// 内容排在哪一栏（屏幕坐标）。
    let area: PageRegion
    let onConfirmed: () -> Void
    let onCancel: () -> Void

    @State private var progress: Double = 0

    var body: some View {
        PensieveEraseSheet(spread: spread, area: area, progress: progress, onCancel: onCancel, onHoldConfirmed: onConfirmed,
                           onHoldPressingChanged: { pressing in
            // 墨线和按住的时间同步长：线满的那一刻正是手势判定完成的那一刻。松手退回去要快，让人看得出「没删」。
            withAnimation(pressing ? .linear(duration: PensieveLook.eraseHoldDuration) : .easeOut(duration: PensieveLook.closeDuration / 2)) {
                progress = pressing ? 1 : 0
            }
        })
    }
}

/// 确认页本身：给定进度就能画（预览测试渲染「按住到一半」）；按住手势只在「全部删掉」那块字上。
struct PensieveEraseSheet: View {
    let spread: SpreadGeometry
    let area: PageRegion
    /// 墨线画到哪了：0…1。
    let progress: Double
    var onCancel: () -> Void = {}
    /// 在「全部删掉」上按满时长：真的删。
    var onHoldConfirmed: () -> Void = {}
    /// 按下 / 松开「全部删掉」：驱动墨线长出或退回。
    var onHoldPressingChanged: (Bool) -> Void = { _ in }
    /// 只给预览测试：把按住区染成这个颜色，看得清手势到底挂在哪一块。App 里永远是 nil。
    var holdAreaTint: Color?

    var body: some View {
        let look = PensieveLook.self
        let tint = look.silver
        let glyph = PensievePages.titleGlyph
        let word = try? PensievePages.handwrite(look.eraseHoldWord, glyph: glyph, width: area.width, seed: look.layoutSeed)
        ZStack(alignment: .topLeading) {
            PaperBackground(spread: spread)
            Color(.sRGB, red: tint.red, green: tint.green, blue: tint.blue, opacity: look.veilAlpha)
            VStack(spacing: glyph) {
                PrintedNotice(text: look.eraseExplanation)
                if let word {
                    ZStack(alignment: .topLeading) {
                        HandwritingReplayView(sequence: word.sequence, playback: .finished)
                        HoldLine(width: word.region.width, y: word.region.bottom + look.holdLineGapInGlyphs * glyph)
                            .trim(from: 0, to: progress)
                            .stroke(PageAppearance.ink, style: StrokeStyle(lineWidth: PageAppearance.userInkWidth * look.holdLineWidthRatio, lineCap: .round))
                    }
                    .frame(width: word.region.right, height: word.region.bottom + look.holdLineGapInGlyphs * glyph * 2)
                    .modifier(holdToErase(padding: glyph * look.tapPaddingInGlyphs))
                    .accessibilityElement()
                    .accessibilityLabel(look.eraseHoldWord)
                    .accessibilityAddTraits(.isButton)
                } else {
                    // 字形数据读不出来：照样能删（按住这几个印刷体字），不让人卡在这一页。
                    PrintedNotice(text: look.eraseHoldWord)
                        .modifier(holdToErase(padding: glyph * look.tapPaddingInGlyphs))
                }
                PrintedNotice(text: look.eraseHoldHint, style: PaperLook.Printed.openingHint)
                PrintedNotice(text: look.eraseBack)
                    .padding(glyph * look.tapPaddingInGlyphs)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onCancel)
                    .accessibilityAddTraits(.isButton)
            }
            .frame(width: area.width, height: area.height)
            .offset(x: area.left, y: area.top)
        }
        .frame(width: spread.bounds.width, height: spread.bounds.height, alignment: .topLeading)
    }

    private func holdToErase(padding: Double) -> HoldToErase {
        HoldToErase(padding: padding, tint: holdAreaTint, onConfirmed: onHoldConfirmed, onPressingChanged: onHoldPressingChanged)
    }
}

/// 「全部删掉」的按住区：字四周加一点余量，只有这一块认按住。
private struct HoldToErase: ViewModifier {
    let padding: Double
    let tint: Color?
    let onConfirmed: () -> Void
    let onPressingChanged: (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(tint ?? .clear)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: PensieveLook.eraseHoldDuration, maximumDistance: PensievePages.titleGlyph,
                                perform: onConfirmed, onPressingChanged: onPressingChanged)
    }
}

/// 按住时字下面长出来的那道线（手画的线不是直的，略弯）。
nonisolated private struct HoldLine: Shape {
    let width: Double
    let y: Double

    func path(in rect: CGRect) -> Path {
        let bend = PensieveLook.underlineBendInGlyphs * PensievePages.titleGlyph
        var path = Path()
        path.move(to: CGPoint(x: 0, y: y))
        path.addQuadCurve(to: CGPoint(x: width, y: y - bend), control: CGPoint(x: width * 0.5, y: y + bend))
        return path
    }
}
