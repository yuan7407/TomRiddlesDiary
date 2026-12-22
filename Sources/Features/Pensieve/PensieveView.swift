//
//  PensieveView.swift
//  模块：Features/Pensieve（冥想盆，计划 Q3–Q5，2026-12-15）
//
//  文件职责：冥想盆打开后的翻看界面——一张泛着银光的纸，他把记得的东西和你们的对话一页页手写在上面。
//  · 对开时一屏两页（他那两栏，`ReplyComposer.facingColumns`），外屏一页；左右划翻页（往右划翻回前面，同半合翻旧页的方向）。
//  · 他的字用 `HandwritingReplayView(.finished)`（干墨），你那句用 `InkImpression`（沉进纸里的褐墨）。
//  · 最后一页：语言三项、声音开着 / 关着（当前项下面一道墨线）与「删除全部日记」——点它只翻出确认页（`PensieveEraseConfirm`），不会直接删。
//    已经同意时还有「撤回同意」（2026-12-22），点了当场生效并印一句「已经撤回」。
//    声音点了当场生效（`DiaryPageView` 把绑定接到 `DiarySound.setEnabled(_:)`）；语言下次启动生效。
//  · 记忆或历史读不出、有字写不出来：用印刷体如实印出来（印刷的是系统，`PrintedNotice`）。
//  · 当前那一项（语言、声音）除了墨线，还给 VoiceOver 报「已选」（`.isSelected`，2026-12-17 冥想盆后续审阅补）：
//    墨线只看得见，读屏时两行原来都只是普通按钮。墨线和「已选」用同一个判断（`isCurrent`），不会一个标了另一个没标。
//
//  ── 为什么不会和书写冲突 ──
//  这一层盖住整张纸、接住全部手势（`contentShape` + 拖动手势），下面的画布收不到触摸，所以翻页那一划不会落墨。
//  关回用左下角同一个位置的盆（按钮在这一层之上，由 `DiaryPageView` 放）。
//
//  ── 为什么先显示银雾 ──
//  一份长历史要排几十页（`PensievePages` 在后台排），排好之前这一层只有银雾，不让人对着一张空纸以为盆里什么都没有。
//
import SwiftUI

/// 翻看界面。排页在后台跑，排好前是银雾。
struct PensieveView: View {
    let spread: SpreadGeometry
    /// 一屏里的几栏（屏幕坐标）：对开两栏、外屏一栏。
    let columns: [PageRegion]
    let name: String?
    let summary: String?
    let archive: ConversationArchive
    /// 记忆、历史出了什么问题（印刷体）。空 = 好好的。
    let problems: [String]
    @Binding var language: AppLanguage
    /// 声音开着没有（决策 100）。
    @Binding var soundOn: Bool
    /// 这一次运行里改过语言没有：改过就印「下次打开时生效」。
    let languageChanged: Bool
    /// 现在有没有可撤回的同意。
    let hasConsent: Bool
    /// 点了「撤回同意」。
    let onWithdrawConsent: () -> Void
    /// 两步确认都过了，真的删。
    let onErase: () -> Void

    /// 这一次打开里刚撤回过：印一句「已经撤回」，不让人点了却看不出生效没有。
    @State private var withdrewConsent = false
    @Environment(\.openURL) private var openURL
    @State private var book: Result<PensieveBook, Error>?
    @State private var screen = 0
    @State private var confirmingErase = false

    private var layoutKey: [Double] {
        [columns.map(\.width).min() ?? 0, columns.map(\.height).min() ?? 0, Double(archive.turns.count),
         Double(summary?.count ?? -1), Double(name?.count ?? -1), hasConsent ? 1 : 0]
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch book {
            case .success(let book):
                PensieveLeaves(spread: spread, columns: columns, book: book, screen: screen, language: language, soundOn: soundOn,
                               notices: problems + uncoveredNotice(book) + (languageChanged ? [PensieveLook.languageTakesEffectLater] : [])
                                   + (withdrewConsent ? [PensieveLook.withdrawnNotice] : []),
                               onTarget: act)
            case .failure(let error):
                PaperBackground(spread: spread)
                PrintedNotice(text: PensieveLook.layoutFailed(String(describing: type(of: error))))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case nil:
                PensieveMist(progress: 1, anchor: .bottomLeading)
            }
            if confirmingErase {
                PensieveEraseConfirm(spread: spread, area: columns.last ?? spread.bounds,
                                     onConfirmed: onErase, onCancel: { confirmingErase = false })
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: BookFeel.Impression.swipeDistance / 2).onEnded(swiped))
        .task(id: layoutKey) { await layOut() }
        .accessibilityLabel(PensieveLook.accessibilityLabel)
    }

    private var pagesPerScreen: Int { max(1, columns.count) }

    private func layOut() async {
        let width = columns.map(\.width).min() ?? 0, height = columns.map(\.height).min() ?? 0
        let name = name, summary = summary, archive = archive, hasConsent = hasConsent
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                try PensievePages.make(name: name, summary: summary, archive: archive,
                                       columnWidth: width, columnHeight: height, calendar: .current,
                                       canWithdrawConsent: hasConsent)
            }
        }.value
        book = result
        if case .success(let made) = result { screen = min(screen, Self.screenCount(made.pages.count, perScreen: pagesPerScreen) - 1) }
    }

    static func screenCount(_ pages: Int, perScreen: Int) -> Int {
        max(1, (pages + perScreen - 1) / perScreen)
    }

    private func swiped(_ value: DragGesture.Value) {
        guard !confirmingErase, case .success(let made) = book else { return }
        let look = BookFeel.Impression.self
        let last = Self.screenCount(made.pages.count, perScreen: pagesPerScreen) - 1
        withAnimation(.easeInOut(duration: look.turnDuration)) {
            if value.translation.width > look.swipeDistance { screen = max(0, screen - 1) }
            else if value.translation.width < -look.swipeDistance { screen = min(last, screen + 1) }
        }
    }

    private func act(_ action: PensieveTarget.Action) {
        switch action {
        case .language(let chosen): language = chosen
        case .sound(let on): soundOn = on
        case .contact: openURL(ConsentSettings.supportURL())
        case .withdrawConsent:
            onWithdrawConsent()
            withdrewConsent = true
        case .erase: withAnimation { confirmingErase = true }
        }
    }

    private func uncoveredNotice(_ book: PensieveBook) -> [String] {
        book.uncoveredCharacters.isEmpty ? [] : [PensieveLook.uncoveredLine(String(book.uncoveredCharacters))]
    }
}

/// 排好的一屏（同步画，预览测试直接渲染它）。
struct PensieveLeaves: View {
    let spread: SpreadGeometry
    let columns: [PageRegion]
    let book: PensieveBook
    /// 第几屏（对开一屏两页）。
    let screen: Int
    let language: AppLanguage
    let soundOn: Bool
    var notices: [String] = []
    var onTarget: (PensieveTarget.Action) -> Void = { _ in }

    var body: some View {
        let look = PensieveLook.self
        let tint = look.silver
        ZStack(alignment: .topLeading) {
            PaperBackground(spread: spread)
            Color(.sRGB, red: tint.red, green: tint.green, blue: tint.blue, opacity: look.veilAlpha)
                .allowsHitTesting(false)
            ForEach(Array(columns.enumerated()), id: \.offset) { offset, column in
                let index = screen * columns.count + offset
                if book.pages.indices.contains(index) {
                    PensievePageView(page: book.pages[index], column: column, language: language,
                                     soundOn: soundOn, onTarget: onTarget)
                }
            }
            if !notices.isEmpty {
                PrintedNotice(text: notices.joined(separator: "\n"))
                    .padding(.horizontal, columns.first?.left ?? 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, max(0, spread.bounds.bottom - (columns.map(\.bottom).max() ?? spread.bounds.bottom)) / 2)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: spread.bounds.width, height: spread.bounds.height, alignment: .topLeading)
    }
}

/// 一页（一栏）：他的字、你那句、能点的那几行。
struct PensievePageView: View {
    let page: PensievePage
    let column: PageRegion
    let language: AppLanguage
    let soundOn: Bool
    let onTarget: (PensieveTarget.Action) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            InkImpression(polylines: page.yours, opacity: PensieveLook.yourInkOpacity, blur: 0)
            HandwritingReplayView(sequence: page.his, playback: .finished)
                .allowsHitTesting(false)
            // 当前语言、当前声音开关下面各一道墨线。
            Canvas { context, _ in
                for target in page.targets where isCurrent(target.action) {
                    let gap = PensieveLook.underlineGapInGlyphs * PensievePages.entryGlyph
                    let y = target.region.bottom + gap
                    var path = Path()
                    path.move(to: CGPoint(x: target.region.left, y: y))
                    // 手画的线不是直的：中间略微往下弯、收尾略往上挑（量在 `PensieveLook.underlineBendInGlyphs`）。
                    let bend = PensieveLook.underlineBendInGlyphs * PensievePages.entryGlyph
                    path.addQuadCurve(to: CGPoint(x: target.region.right, y: y - bend),
                                      control: CGPoint(x: target.region.left + target.region.width * 0.5, y: y + bend))
                    context.stroke(path, with: .color(PageAppearance.ink),
                                   style: StrokeStyle(lineWidth: PageAppearance.userInkWidth, lineCap: .round))
                }
            }
            .allowsHitTesting(false)
            ForEach(Array(page.targets.enumerated()), id: \.offset) { _, target in
                // 点击区比字大一圈，手指好点中。
                let pad = PensievePages.entryGlyph * PensieveLook.tapPaddingInGlyphs
                Color.clear
                    .frame(width: target.region.width + pad * 2, height: target.region.height + pad * 2)
                    .contentShape(Rectangle())
                    .offset(x: target.region.left - pad, y: target.region.top - pad)
                    .onTapGesture { onTarget(target.action) }
                    .accessibilityAddTraits(isCurrent(target.action) ? [.isButton, .isSelected] : .isButton)
                    .accessibilityLabel(Self.label(target.action))
            }
        }
        .frame(width: column.width, height: column.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(page.texts.joined(separator: "\n"))
        .offset(x: column.left, y: column.top)
    }

    /// 这一项是不是当前的选择（下面画墨线、读屏报「已选」）。「删除全部日记」永远不是。
    private func isCurrent(_ action: PensieveTarget.Action) -> Bool {
        action == .language(language) || action == .sound(soundOn)
    }

    private static func label(_ action: PensieveTarget.Action) -> String {
        switch action {
        case .language(.system): PensieveLook.languageFollowsSystem
        case .language(.simplifiedChinese): PensieveLook.languageSimplifiedChinese
        case .language(.english): PensieveLook.languageEnglish
        case .sound(true): PensieveLook.soundTitle + " " + PensieveLook.soundOn
        case .sound(false): PensieveLook.soundTitle + " " + PensieveLook.soundOff
        case .contact: PensieveLook.contactEntry
        case .withdrawConsent: PensieveLook.withdrawEntry
        case .erase: PensieveLook.eraseEntry
        }
    }
}
