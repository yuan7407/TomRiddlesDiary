//
//  ScreenshotDemo.swift
//  模块：Features/Canvas（只在 DEBUG 构建里存在）
//
//  文件职责：拍 App Store 截图用的演示（2026-12-17 预提交批次）。启动参数 `-ScreenshotDemo <场景>`，
//  场景见 `Scene`。界面语言由 `-AppleLanguages` 定，剧本跟着界面语言选中文或英文。
//
//  ── 它假的是哪两样，真的是哪些 ──
//  假的只有两样，都是模拟器上拿不到的输入：
//  一、**你的字**：模拟器上不能用手写，演示用 App 自己的字形数据（`GlyphStrokeLayout` + 他的「手」）把一句话排成笔画，
//     配上时间戳，做成 PencilKit 笔迹放上画布。所以截图里你的字是规整的楷体中线，不是真人的手。
//  二、**他说的话**：DeepSeek 的 key 这几天被拒（用户在修），演示换一个照剧本回话的假魂（`DemoOracle`），
//     剧本按人设写（短、不给建议、结尾把话递回去）。它和 `MockOracleProvider` 一样完全不读你写的字。
//  之后全是 App 的真管道：放上去的笔迹交给 `strokeFinished`，照常停笔成页、被纸喝下去、识别、问魂、
//  按落点排版、手绘化、逐笔重播（带湿墨）、小画、记进冥想盆；冥想盆的翻看页也是真排版。
//
//  ── 为什么纸上不印 DEBUG 那两行 ──
//  Debug 构建平常会在纸上印红色识别诊断和「⚠ DEBUG：上面那段字是写死的假回应」，截图不能带它们
//  （提交材料第 0 节第 1 条）。演示开着时 `DiaryPageView` 不印这两行：拿着这种截图的人已经知道它是演示，
//  而平常（没带这个启动参数）照旧印，测试的人照样分得清假魂和真魂。
//
//  ── 为什么不开场 ──
//  开场白写在纸上会占住「写到一半」「小画」那几张的位置，也让「空白页」不空。所以除了「同意书」那一张，
//  演示都不开场。（原先还有一条理由：开场白只有中文；2026-12-22 起英文界面有自己的开场白。）
//
//  ── 怎么知道该截了 ──
//  每个场景演到该截的那一刻，在 App 的 Documents 里写一个标记文件（`ScreenshotDemoSettings.readyMarkerFileName`），
//  截图脚本等它出现就截。用标记而不是在脚本里数秒：成页要等多久取决于读到的书写节奏，数秒拍不准「写到一半」。
//
//  记忆和对话历史都只在内存里（`vault: nil`）：不碰钥匙串、不留文件，也不会混进你自己的日记。不申请通知权限（没有提醒）。
//
#if DEBUG
import PencilKit
import SwiftUI

enum ScreenshotDemo {
    /// 演哪一张。
    enum Scene: String {
        /// 翻开以后的空白页。
        case blank
        /// 你写了一行字，还没停笔成页。
        case writing
        /// 他的回应正在一笔一笔写（截在写到一半时，笔尖后面还是湿墨）。
        case reply
        /// 他回了一句，并在边上画了一幅小画（写完、墨干了再截）。
        case vignette
        /// 冥想盆开着：他记得的事和按主题排好的对话。
        case pensieve
        /// 第一次翻开：他手写的同意书（写完再截）。
        case consent
    }

    /// 这次启动演哪一张。nil = 没带启动参数，App 照平常跑。
    /// `-ScreenshotDemo reply` 这种启动参数会进 UserDefaults 的参数域，所以直接读键。
    static let scene: Scene? = UserDefaults.standard.string(forKey: "ScreenshotDemo").flatMap(Scene.init(rawValue:))

    // MARK: 剧本

    /// 一轮：你写的、他回的、主题（`PensieveLook.topics` 里的一个）、几天前。
    struct Line {
        let you: String
        let him: String
        let topic: String
        let daysAgo: Int
    }

    struct Script {
        /// 「写字」和「写到一半」两张用的那一轮。
        let sleepless: Line
        /// 「小画」那一张：说到下雨，他画一幅雨（小画清单里的「雨」）。
        let rain: Line
        /// 冥想盆里的对话历史。正好十轮：攒够「原样 5 轮 + 一批 5 轮」才会压出「他记得的事」。
        let history: [Line]
        let name: String
        /// 压记忆时假魂交出来的「他记得的事」。
        let summary: String
    }

    /// 跟界面语言走：中文界面用中文剧本，其余用英文。
    static var script: Script {
        Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? chinese : english
    }

    private static let chinese: Script = {
        let history = [
            Line(you: "中午一个人吃了碗面。", him: "一个人吃面。那家店，你常去？", topic: "日常", daysAgo: 9),
            Line(you: "下了一整天的雨。", him: "一整天？雨停之前，你在哪儿？", topic: "天气", daysAgo: 8),
            Line(you: "妈妈今天打电话了。", him: "她先说的是哪一句，你还记得吗？", topic: "身边的人", daysAgo: 7),
            Line(you: "明天就要交报告了。", him: "还差多少？最难写的是哪一段？", topic: "学习与工作", daysAgo: 6),
            Line(you: "凌晨三点还没睡着。", him: "这么晚了，纸也还醒着。是什么把你留在这儿？", topic: "身体与睡眠", daysAgo: 5),
            Line(you: "今天其实挺开心的。", him: "其实？那份开心，是从哪一刻开始的？", topic: "心情", daysAgo: 4),
            Line(you: "你到底是谁？", him: "我在这些纸页里待了很久。你呢，你是谁？", topic: "这本日记", daysAgo: 3),
            Line(you: "想去海边看一次日出。", him: "日出。你见过最早的一次，是在哪儿？", topic: "愿望与打算", daysAgo: 2),
            Line(you: "和室友吵了一架。", him: "吵到哪一句，你就不想再说了？", topic: "身边的人", daysAgo: 1),
            Line(you: "猫今天让我摸了一下。", him: "就一下，也算。它平时让你靠多近？", topic: "日常", daysAgo: 0),
        ]
        return Script(sleepless: history[4], rain: history[1], history: history, name: "小林",
                      summary: "他叫小林，在赶一份报告，夜里常睡不着。妈妈会打电话来。他想去海边看一次日出。")
    }()

    // 英文只用手写字形表里有的字符（ASCII，直撇号），理由见 `PensieveLook` 文件头。
    private static let english: Script = {
        let history = [
            Line(you: "Had noodles alone at lunch.", him: "Noodles, alone. Is it a place you go often?", topic: "日常", daysAgo: 9),
            Line(you: "It rained all day.", him: "All day? Where were you when it began?", topic: "天气", daysAgo: 8),
            Line(you: "Mum called today.", him: "What did she say first? Do you remember?", topic: "身边的人", daysAgo: 7),
            Line(you: "The report is due tomorrow.", him: "How much is left? Which part is hardest?", topic: "学习与工作", daysAgo: 6),
            Line(you: "Still awake at three.", him: "The page is awake too. What keeps you here?", topic: "身体与睡眠", daysAgo: 5),
            Line(you: "Today was good, actually.", him: "Actually? When did it start being good?", topic: "心情", daysAgo: 4),
            Line(you: "Who are you?", him: "I have lived in these pages a long time. And you?", topic: "这本日记", daysAgo: 3),
            Line(you: "I want to see a sunrise by the sea.", him: "A sunrise. Where was the earliest one you saw?", topic: "愿望与打算", daysAgo: 2),
            Line(you: "Had a fight with my roommate.", him: "At which word did you stop wanting to talk?", topic: "身边的人", daysAgo: 1),
            Line(you: "The cat let me pet her once.", him: "Once counts. How close does she usually let you?", topic: "日常", daysAgo: 0),
        ]
        return Script(sleepless: history[4], rain: history[1], history: history, name: "Sam",
                      summary: "Sam is finishing a report and often can't sleep. Mum calls. Sam wants to see a sunrise by the sea.")
    }()

    // MARK: 装配

    /// 这一张要用的页面模型：内存里的记忆与历史、照剧本回话的假魂、和 App 同一套写字装配（`.forSoul()`）。
    @MainActor
    static func makeModel(for scene: Scene) -> DiaryPageModel {
        let script = Self.script
        let memory = SoulMemory(vault: nil)
        // 只有「同意书」那一张要看到还没同意的样子；其余直接算已经同意（不画那个勾）。
        if scene != .consent { memory.grantSharingConsent(at: Date()) }
        let archive = SoulArchive(vault: nil)
        if scene == .pensieve {
            for line in script.history {
                let date = Calendar.current.date(byAdding: .day, value: -line.daysAgo, to: Date()) ?? Date()
                archive.record(ArchivedTurn(date: date, kind: .wrote, you: line.you, him: line.him, topic: line.topic))
                memory.record(OracleTurn(you: line.you, him: line.him), name: script.name)
            }
        }
        let line: Line? = switch scene {
        case .reply, .writing: script.sleepless
        case .vignette: script.rain
        case .blank, .pensieve, .consent: nil
        }
        let reply = line.map { line in
            OracleReply(text: line.him, heard: line.you, topic: line.topic, vignette: scene == .vignette ? "雨" : nil)
        }
        return DiaryPageModel(oracle: DemoOracle(reply: reply, summary: script.summary), composer: .forSoul(),
                              memory: memory, archive: archive)
    }

    /// 照剧本回话的假魂。完全不读你写的字（同 `MockOracleProvider`），所以 `producesCannedReplies` 照实是 true。
    nonisolated struct DemoOracle: OracleProvider {
        /// 这一张他回的那一句。nil = 这一张不该有人问他。
        let reply: OracleReply?
        let summary: String

        var producesCannedReplies: Bool { true }

        func respond(to request: OracleRequest) async throws -> OracleReply {
            try? await Task.sleep(for: ScreenshotDemoSettings.thinkingTime)
            guard let reply else { throw OracleFailure.nothingToSay }
            return reply
        }

        func condenseMemory(previous: String?, turns: [OracleTurn]) async throws -> String {
            summary
        }
    }

    // MARK: 演

    /// 演到该截的那一刻，写下标记。
    /// - Parameters:
    ///   - openCover: 把封面翻开（和 `-PensieveDemo` 一样，不用手滑）。
    ///   - togglePensieve: 点一下左下角的盆。
    @MainActor
    static func run(_ scene: Scene, model: DiaryPageModel, openCover: () -> Void, togglePensieve: () -> Void) async {
        let marker = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(ScreenshotDemoSettings.readyMarkerFileName)
        if let marker { try? FileManager.default.removeItem(at: marker) }

        // 等界面把页面尺寸和姿态报上来：没有合页的 iPhone 要等 `BookFeel.hingeSilenceSeconds` 才报。
        while model.writableArea == nil || model.posture == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        openCover()
        try? await Task.sleep(for: .seconds(ScreenshotDemoSettings.coverSettleSeconds))

        switch scene {
        case .blank:
            break
        case .consent:
            await waitForReply(on: model, toReach: nil)
        case .writing:
            if let drawing = yourHandwriting(script.sleepless.you, on: model) { model.debugPlaceHandwriting(drawing) }
        case .reply, .vignette:
            let line = scene == .reply ? script.sleepless : script.rain
            guard let drawing = yourHandwriting(line.you, on: model) else { break }
            model.debugPlaceHandwriting(drawing)
            // 从这里起和你真写完一样：停笔、成页、喝字、识别、问魂、写。
            model.strokeFinished(drawing)
            await waitForReply(on: model, toReach: scene == .reply ? ScreenshotDemoSettings.midReplyFraction : nil)
        case .pensieve:
            // 十轮攒够了一批：请假魂压一次，冥想盆第一页才有「他记得的事」。
            await model.memory.foldIfNeeded(using: DemoOracle(reply: nil, summary: script.summary))
            togglePensieve()
            try? await Task.sleep(for: .seconds(ScreenshotDemoSettings.pensieveSettleSeconds))
        }

        if let marker { try? Data(scene.rawValue.utf8).write(to: marker) }
        print("── 截图演示 ── 「\(scene.rawValue)」可以截了")
    }

    /// 等他正在写的那段写到某个进度。
    /// - Parameter fraction: 写到整段时长的这个比例就返回；nil = 等写完、墨干透。
    ///   他说不出话（纸上印了失败那句）也返回：截出来一眼就看得出演示坏了，不悄悄等下去。
    @MainActor
    private static func waitForReply(on model: DiaryPageModel, toReach fraction: Double?) async {
        while true {
            if case .soulSilent = model.phase { return }
            if let reply = model.reply, case .playing(let since) = reply.playback {
                let total = reply.sequence.totalDuration
                let target = fraction.map { total * $0 }
                    ?? total + BookFeel.inkDrying.dryingTime + ScreenshotDemoSettings.afterDryingMarginSeconds
                if (ContinuousClock.now - since).inSeconds >= target { return }
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// 把一句话排成「你写的」PencilKit 笔迹：写在你那一页（对开时是右页那一栏，单页时是可书写区域）的上部，
    /// 用画布同一支笔（`PageAppearance.ink`、`userInkWidth`），每一笔按运笔速度配时间戳、笔与笔之间留抬笔的空。
    @MainActor
    private static func yourHandwriting(_ text: String, on model: DiaryPageModel) -> PKDrawing? {
        guard let area = model.facingColumns?.trailing ?? model.writableArea else { return nil }
        let size = HandwritingFeel.referenceGlyphHeightInPoints
        let laidOut: LaidOutGlyphStrokes
        do {
            laidOut = try GlyphStrokeLayout(rules: BookFeel.lineBreaking).layOut(text, configuration: GlyphStrokeLayoutConfiguration(
                glyphSize: size, lineWidth: area.width, lineSpacingRatio: SoulHand.lineSpacingRatio,
                origin: CGPoint(x: area.left, y: area.top + area.height * ScreenshotDemoSettings.yourLineTopOfArea),
                // 换一个种子：你的字和他的字不该抖得一模一样。
                hand: ReplyComposer.hand(seed: HandwritingFeel.defaultSeed &+ 1)
            ))
        } catch {
            print("── 截图演示 ── 排不出你的字：\(error)")
            return nil
        }

        // 先算每一笔写多久，再从「现在往前倒推」排起笔时刻：这几笔就像是刚刚写完的。
        let speed = ScreenshotDemoSettings.penSpeedPointsPerSecond
        let timed = laidOut.polylines.map { line -> [TimeInterval] in
            var offsets: [TimeInterval] = [0]
            for (a, b) in zip(line.points, line.points.dropFirst()) {
                offsets.append(offsets[offsets.count - 1] + hypot(b.x - a.x, b.y - a.y) / speed)
            }
            return offsets
        }
        let total = timed.reduce(0) { $0 + ($1.last ?? 0) + ScreenshotDemoSettings.penLiftSeconds }
        var start = Date().addingTimeInterval(-total)
        let ink = PKInk(.pen, color: UIColor(PageAppearance.ink))
        let width = PageAppearance.userInkWidth
        var strokes: [PKStroke] = []
        for (line, offsets) in zip(laidOut.polylines, timed) {
            let points = zip(line.points, offsets).map { point, offset in
                PKStrokePoint(location: CGPoint(x: point.x, y: point.y), timeOffset: offset,
                              size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            strokes.append(PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: start)))
            start = start.addingTimeInterval((offsets.last ?? 0) + ScreenshotDemoSettings.penLiftSeconds)
        }
        return PKDrawing(strokes: strokes)
    }
}
#endif
