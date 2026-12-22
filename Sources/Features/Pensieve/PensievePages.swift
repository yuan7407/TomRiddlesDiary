//
//  PensievePages.swift
//  模块：Features/Pensieve（冥想盆，计划 Q3，2026-12-15；装配层：串起 Handwriting 的排版与 StrokeEngine 的手绘化）
//
//  文件职责：把「他记得的」和对话历史排成一页一页手写的纸——翻看界面的内容。
//
//  ── 排什么、按什么顺序 ──
//  · 第一页「他记得的」：他叫你什么、「记得的事」（`DiaryMemory`）。
//  · 之后按 `ConversationArchive.sections`：主题标题，每天一行日期（`PageNumerals.dateLine`，跟界面语言），每一轮你那句（褐墨）与他那句。
//  · 最后一页：语言三项、声音开着 / 关着两项（2026-12-17，决策 100 的开关界面）、「联系我们，举报回应」与已经同意时的「撤回同意」（2026-12-22），
//    最底下一行「删除全部日记」（计划 Q4/Q5）。
//    这几行是可以点的（`PensieveTarget`）。声音和语言用同一种样子：一节标题、几行选项、当前项下面一道墨线。
//  全部是他的手写（用户要「全部手绘」）：他的字走 `GlyphStrokeLayout` + `ReplyComposer.hand(seed:)` 的手排 + `StrokePipeline` 手绘化，
//  和他写在纸上的字同一套；你那句同样排成笔画，但用沉进纸里的褐墨画（`InkImpression`），一眼分得出谁说的。
//
//  ── 一页就是一栏 ──
//  对开时一屏两栏（两页），外屏一栏。按栏的高度分页、绝不越栏：一段放不下就在字中间拆到下一页（一段记得的事可能有 200 字）。
//  坐标都相对于栏的左上角，界面按栏的位置平移，所以同一份排好的页对开和外屏都能用（栏宽不同时要重排）。
//
//  ── 为什么 nonisolated、能在后台跑 ──
//  一份长历史要排几十页、手绘化几千笔，放在主线程上点开冥想盆会卡住。界面先显示银雾，后台排好再翻出来。
//
//  缺笔顺数据的字（表情符号之类）写不出来：不静默丢掉，收进 `PensieveBook.uncoveredCharacters` 由界面如实印出来。
//
import Foundation

/// 翻看页上一处能点的地方（相对于栏左上角）。
nonisolated struct PensieveTarget: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case language(AppLanguage)
        /// 声音开（true）或关（false）。点了当场生效，接 `DiarySound.setEnabled(_:)`。
        case sound(Bool)
        /// 打开支持页：联系我们、举报一句不合适的回应。
        case contact
        /// 撤回「把日记交给模型读」的同意。点了当场生效，接 `DiaryPageModel.revokeSharingConsent()`。
        case withdrawConsent
        case erase
    }

    let action: Action
    let region: PageRegion
}

/// 排好的一页（一栏）。
nonisolated struct PensievePage: Equatable, Sendable {
    /// 他的字：标题、日期、他记得的事、他回的话、语言项、声音项与删除项。手绘化过，坐标相对于栏左上角。
    let his: StrokeSequence
    /// 你那句（褐墨压痕）。
    let yours: [Polyline]
    let targets: [PensieveTarget]
    /// 这一页上写了哪些话（按顺序；拆到下一页的那一截各算各的）。读屏用它念出手写的内容（手写的墨读屏读不出）。
    let texts: [String]
}

nonisolated struct PensieveBook: Equatable, Sendable {
    let pages: [PensievePage]
    /// 没有笔顺数据、因此没写出来的字。非空时界面要印出来。
    let uncoveredCharacters: [Character]
}

nonisolated enum PensievePages {
    /// 排一整本。
    /// - Parameters:
    ///   - name: 他叫你什么（`DiaryMemory.name`）。
    ///   - summary: 记得的事（`DiaryMemory.summary`）。
    ///   - columnWidth: 一栏的宽（点）。对开时取两栏里窄的那个。
    ///   - columnHeight: 一栏的高（点）。
    ///   - calendar: 按哪个日历切天、写日期。
    ///   - canWithdrawConsent: 现在有没有可撤回的同意。没有就不排「撤回同意」那一行。
    ///   - chinese: 日期写中文还是英文（界面语言，`InterfaceLanguage`）。
    /// - Throws: 字形数据本身读不出来（`GlyphStrokeLookupFailure.resourceUnavailable`）；或一栏连一行字都放不下。
    static func make(
        name: String?,
        summary: String?,
        archive: ConversationArchive,
        columnWidth: Double,
        columnHeight: Double,
        calendar: Calendar,
        canWithdrawConsent: Bool = false,
        chinese: Bool = InterfaceLanguage.isChinese()
    ) throws -> PensieveBook {
        let look = PensieveLook.self
        let entry = entryGlyph, title = titleGlyph
        var blocks: [Block] = []
        // 第一页：他记得的。
        blocks.append(Block(text: look.rememberedTitle, ink: .his, glyph: title))
        blocks.append(Block(text: name.map(look.nameLine) ?? look.noNameLine, ink: .his, glyph: entry))
        blocks.append(Block(text: look.summaryTitle, ink: .his, glyph: title, gapInGlyphs: look.sectionGapInGlyphs))
        blocks.append(Block(text: summary ?? look.noSummaryLine, ink: .his, glyph: entry))
        // 之后：按主题、按天。
        let sections = archive.sections(topics: look.topics, fallback: look.fallbackTopic, calendar: calendar)
        if sections.isEmpty {
            blocks.append(Block(text: look.emptyArchiveLine, ink: .his, glyph: entry, gapInGlyphs: look.sectionGapInGlyphs))
        }
        for (index, section) in sections.enumerated() {
            blocks.append(Block(text: look.title(forTopic: section.topic), ink: .his, glyph: title,
                                gapInGlyphs: look.sectionGapInGlyphs, startsNewPage: index == 0))
            for day in section.days {
                let parts = calendar.dateComponents([.month, .day, .weekday], from: day.day)
                let line = PageNumerals.dateLine(month: parts.month ?? 1, day: parts.day ?? 1, weekday: parts.weekday ?? 1, chinese: chinese)
                blocks.append(Block(text: line, ink: .his, glyph: entry))
                for turn in day.turns {
                    let you: String = switch turn.kind {
                    case .wrote: turn.you
                    case .drew: look.drewLine(turn.you)
                    case .unclear: look.unclearLine
                    }
                    blocks.append(Block(text: you, ink: .yours, glyph: entry))
                    blocks.append(Block(text: turn.him, ink: .his, glyph: entry))
                }
            }
        }
        // 最后一页：语言、声音与删除。
        blocks.append(Block(text: look.languageTitle, ink: .his, glyph: title, startsNewPage: true))
        let languages: [(AppLanguage, String)] = [
            (.system, look.languageFollowsSystem),
            (.simplifiedChinese, look.languageSimplifiedChinese),
            (.english, look.languageEnglish),
        ]
        for (language, text) in languages {
            blocks.append(Block(text: text, ink: .his, glyph: entry, gapInGlyphs: look.optionGapInGlyphs,
                                target: .language(language), splittable: false))
        }
        blocks.append(Block(text: look.soundTitle, ink: .his, glyph: title, gapInGlyphs: look.sectionGapInGlyphs))
        for (on, text) in [(true, look.soundOn), (false, look.soundOff)] {
            blocks.append(Block(text: text, ink: .his, glyph: entry, gapInGlyphs: look.optionGapInGlyphs,
                                target: .sound(on), splittable: false))
        }
        blocks.append(Block(text: look.contactEntry, ink: .his, glyph: entry, gapInGlyphs: look.sectionGapInGlyphs,
                            target: .contact, splittable: false))
        if canWithdrawConsent {
            // 间距用整节的那一档：点击区比字上下各大半个字（`tapPaddingInGlyphs`），挨得近了点「联系我们」会点成撤回。
            blocks.append(Block(text: look.withdrawEntry, ink: .his, glyph: entry, gapInGlyphs: look.sectionGapInGlyphs,
                                target: .withdrawConsent, splittable: false))
        }
        blocks.append(Block(text: look.eraseEntry, ink: .his, glyph: entry, target: .erase, splittable: false,
                            anchoredToBottom: true))

        var writer = try Writer(width: columnWidth, height: columnHeight)
        for block in blocks { try writer.write(block) }
        return writer.finish()
    }

    /// 条目与标题的字高（点）。
    static var entryGlyph: Double { HandwritingFeel.referenceGlyphHeightInPoints * PensieveLook.entryGlyphRatio }
    static var titleGlyph: Double { HandwritingFeel.referenceGlyphHeightInPoints * PensieveLook.titleGlyphRatio }

    /// 单写一句（确认页上的「全部删掉」）：他的手、手绘化过，左上角在 (0, 0)。
    static func handwrite(_ text: String, glyph: Double, width: Double, seed: UInt64) throws -> (sequence: StrokeSequence, region: PageRegion) {
        let laid = try lay(text, glyph: glyph, width: width, seed: seed)
        let sequence = StrokePipeline().process(laid.polylines,
                                                configuration: HandwritingFeel.humanizerConfiguration(referenceScale: glyph),
                                                seed: seed)
        return (sequence, laid.region)
    }

    // MARK: 排版

    private struct Block {
        enum Ink { case his, yours }
        let text: String
        let ink: Ink
        let glyph: Double
        var gapInGlyphs: Double = PensieveLook.entryGapInGlyphs
        var startsNewPage = false
        var target: PensieveTarget.Action?
        /// 能不能在字中间拆到下一页。能点的那几行不拆。
        var splittable = true
        /// 贴着栏底写（「删除全部日记」）。
        var anchoredToBottom = false
    }

    /// 排好、挪到左上角 (0, 0) 的一段字。
    private struct Laid {
        let polylines: [Polyline]
        let region: PageRegion
        let uncovered: [Character]
    }

    /// 排一段字并挪到左上角：手排会让行首左右抖、整行往右上斜，所以按墨的外框而不是排版原点对齐，栏的边才守得住。
    /// 太宽（右倾与抖动把最后一个字推出栏外）就按超出的量收窄再排，最多三次。
    private static func lay(_ text: String, glyph: Double, width: Double, seed: UInt64) throws -> Laid {
        let layout = GlyphStrokeLayout(rules: BookFeel.lineBreaking)
        var lineWidth = width
        var result: Laid?
        for _ in 0 ..< 3 {
            let laidOut = try layout.layOut(text, configuration: GlyphStrokeLayoutConfiguration(
                glyphSize: glyph, lineWidth: lineWidth, lineSpacingRatio: SoulHand.lineSpacingRatio,
                origin: CGPoint(x: 0, y: 0), hand: ReplyComposer.hand(seed: seed)
            ))
            guard let box = laidOut.boundingBox else {
                return Laid(polylines: [], region: PageRegion(left: 0, top: 0, width: 0, height: 0), uncovered: laidOut.uncoveredCharacters)
            }
            let dx = -min(0, box.left), dy = -box.top
            let moved = laidOut.polylines.map { line in
                Polyline(points: line.points.map { Point2D(x: $0.x + dx, y: $0.y + dy) })
            }
            let region = PageRegion(left: box.left + dx, top: 0, width: box.width, height: box.height)
            result = Laid(polylines: moved, region: region, uncovered: laidOut.uncoveredCharacters)
            guard region.right > width else { break }
            lineWidth -= region.right - width
            guard lineWidth > glyph else { break }
        }
        return result!
    }

    /// 一栏一栏往下写。
    private struct Writer {
        let width: Double
        let height: Double
        private var pages: [PensievePage] = []
        private var his: [Polyline] = []
        private var yours: [Polyline] = []
        private var targets: [PensieveTarget] = []
        private var texts: [String] = []
        private var cursor = 0.0
        private var uncovered: [Character] = []
        private var serial: UInt64 = 0

        init(width: Double, height: Double) throws {
            self.width = width
            self.height = height
            // 一栏连一行条目都放不下：排不出来就是排不出来，不写到栏外。
            guard height >= PensievePages.titleGlyph * SoulHand.lineSpacingRatio, width >= PensievePages.titleGlyph * 2 else {
                throw ReplyPlacementFailure.noRoomOnThisPage
            }
        }

        private var pageIsEmpty: Bool { texts.isEmpty }

        private mutating func nextSeed() -> UInt64 {
            serial += 1
            return PensieveLook.layoutSeed &+ serial
        }

        mutating func write(_ block: Block) throws {
            if block.startsNewPage, !pageIsEmpty { turnPage() }
            var remaining = Array(block.text)
            while !remaining.isEmpty {
                let gap = pageIsEmpty ? 0 : block.gapInGlyphs * block.glyph
                let available = height - cursor - gap
                let seed = nextSeed()
                let whole = try lay(String(remaining), glyph: block.glyph, width: width, seed: seed)
                if block.anchoredToBottom {
                    if whole.region.height > available {
                        guard !pageIsEmpty else { throw ReplyPlacementFailure.noRoomOnThisPage }
                        turnPage()
                        continue
                    }
                    place(whole, text: String(remaining), block: block, top: height - whole.region.height)
                    remaining = []
                } else if whole.region.height <= available {
                    place(whole, text: String(remaining), block: block, top: cursor + gap)
                    remaining = []
                } else {
                    // 放不下：能拆就找最长的、放得下的那一截（二分），剩下的到下一页接着写。
                    var fits = 0
                    var best: Laid?
                    if block.splittable {
                        var low = 1, high = remaining.count - 1
                        while low <= high {
                            let mid = (low + high) / 2
                            let trial = try lay(String(remaining.prefix(mid)), glyph: block.glyph, width: width, seed: seed)
                            if trial.region.height <= available { fits = mid; best = trial; low = mid + 1 } else { high = mid - 1 }
                        }
                    }
                    if let best, fits > 0 {
                        place(best, text: String(remaining.prefix(fits)), block: block, top: cursor + gap)
                        remaining.removeFirst(fits)
                    } else if pageIsEmpty {
                        // 空栏里一行都放不下（init 已经挡掉了这种栏），走到这里说明是一行就比栏高：如实报错。
                        throw ReplyPlacementFailure.noRoomOnThisPage
                    }
                    turnPage()
                }
            }
        }

        private mutating func place(_ laid: Laid, text: String, block: Block, top: Double) {
            texts.append(text)
            let moved = laid.polylines.map { line in Polyline(points: line.points.map { Point2D(x: $0.x, y: $0.y + top) }) }
            switch block.ink {
            case .his: his += moved
            case .yours: yours += moved
            }
            if let action = block.target {
                targets.append(PensieveTarget(action: action, region: PageRegion(
                    left: laid.region.left, top: top, width: laid.region.width, height: laid.region.height)))
            }
            for character in laid.uncovered where !uncovered.contains(character) { uncovered.append(character) }
            cursor = max(cursor, top + laid.region.height)
        }

        private mutating func turnPage() {
            guard !pageIsEmpty else { return }
            let seed = PensieveLook.layoutSeed &+ UInt64(pages.count)
            let sequence = StrokePipeline().process(
                his,
                configuration: HandwritingFeel.humanizerConfiguration(referenceScale: PensievePages.entryGlyph),
                seed: seed
            )
            pages.append(PensievePage(his: sequence, yours: yours, targets: targets, texts: texts))
            texts = []
            his = []
            yours = []
            targets = []
            cursor = 0
        }

        mutating func finish() -> PensieveBook {
            turnPage()
            return PensieveBook(pages: pages, uncoveredCharacters: uncovered)
        }
    }
}
