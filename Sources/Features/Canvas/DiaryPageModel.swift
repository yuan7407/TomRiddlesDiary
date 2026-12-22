//
//  DiaryPageModel.swift
//  模块：Features/Canvas（一页日记此刻的状态）
//
//  文件职责：管住「这一页正在发生什么」——你在写、写完了、要成页了、已经收下了，
//  以及魂那段回应播到哪儿了。落笔与抬笔的事件进来，阶段与打断的结果出去。
//
//  为什么要单独一个类而不是留在视图的 @State 里（2026-08-29）：
//  成页判断是一条**按时间轮询**的循环（每 0.1 秒问一次 `PageCommitTrigger`），
//  而它每次都要读三个会在等待期内变化的值：经过时间、笔是否悬停、识别有没有返回。
//  写在 SwiftUI 视图里的话，循环所在的闭包捕获的是视图那个**结构体值**，
//  读到的可能不是最新的状态，这类问题不会报错、只会偶发地判断错。
//  用一个引用类型持有这些状态，循环读到的一定是当前值。
//
//  ── 2026-08-29 修的一个自己造的 bug：用户写的笔画写完就从纸上消失 ──
//
//  症状：写完一笔，墨迹消失。但笔画数据全在（读数显示笔数 6、采样点 353，
//  识别也认出了 `hell`），纸的底色也还在——也就是说 PencilKit 的数据和视图都是好的，
//  只有已画的墨没被重绘出来。
//
//  原因：倒计时循环每 0.1 秒往 `phase` 写一次值，**而且值没变也写**
//  （`.waiting` → `.waiting`），再加上原先 `.aboutToRespond` 还带着每帧都在变的
//  「还剩几秒」。`@Observable` 不比较新旧值，于是从抬笔那一刻起界面每秒重建十次，
//  一直到成页。PencilKit 的墨迹层被反复标记为需要重绘，而模拟器空闲时会冻结
//  渲染循环（见 `MEMORY.md` 已知陷阱），重绘一直没发生，墨就没了。
//
//  两处改法：一、阶段只在真的变化时才发布（`setPhase`）；
//  二、阶段不再携带高频变化的数据。改完一次等待期只发布四次（等待 → 预告 →
//  读懂 → 已收下），而不是几十次。
//
//  这条修复的长期守卫是 `DiaryPageModelTests.testPhaseIsPublishedOnlyWhenItActuallyChanges`
//  （一轮等待期只许发布个位数次阶段变化）。当时另加的临时计数器已于同日删除——
//  它的用途只是让人从界面上读出发布次数，而那件事测试已经在管了。
//
//  ── 2026-12-15：冥想盆（计划 Q 组）──
//  每一轮写上纸的回应另记进 `archive`（对话历史，加密落盘，只给冥想盆看；2026-12-16 起上纸成功之后才记）；`retire()` 给「删除全部日记」用：
//  删文件之前先让这一页停下，不让还在路上的那一轮把旧记忆写回去。
//
//  ── 2026-12-16：冥想盆开着时回应先不写；画的那一轮用哪种语言回（用户定）──
//  冥想盆开着时到的回应攒在 `heldForPensieve`，关上（`pensieveClosed()`）再逐笔写；请求照常发。
//  请求带上 `drawingLanguage`：记住的当前主要语言（写字那一轮顺带记进记忆），没有就是默认回复语言。
//
//  ── 2026-12-15：回应边上的小画（计划 V 组，决策 99）──
//  模型在回答里多给一行「小画：」（默认「无」）。这里用 `VignetteGate` 再拦一道：危机轮次（关照：是）一律不画、
//  清单外不画、离上一次不到 `VignetteLook.minimumRoundsBetween` 轮不画（本次启动内计数，不落盘）。
//  选中的小画交给 composer 画在回应边上，是回应笔画序列的最后几笔，所以和字一起被打断、一起沉进旧页、一起进占用图。
//  只有「写上纸的、带小画的」那一轮才算「画过」：旁边放不下没画成，不占限频的名额。开场不画小画。
//
//  已知的产品问题（不在本步解决，别当成已解决）：
//  一、成页时识别的是**整页**，也就是包含之前已经收下过的内容。真实产品里
//  魂不该把旧内容再读一遍。怎么切分「这一轮写的」取决于版式决定（用户在哪写、
//  魂在哪回应），那个决定还没做，见 `MEMORY.md` 待决项。
//  二、每抬一次笔就识别一次整页。这么做是有原因的——终止标点加速信号需要在
//  成页**之前**就知道你写了句号，而识别是异步的，等到成页再识别就永远来不及。
//  代价是识别频率随页面变长而变贵。真机测出识别延迟后若发现太贵，就把它降级成
//  只在成页时识别，同时失去标点加速（属计划 B 性能优化）。
//
//  2026-11-19：开场不再替你在右页划那道线（用户要求取消），只写他的两句，提示留在原处。
//  同日：他哪一句报了名字（`OracleReply.revealedIdentity`）就记进记忆，请求里也带上「他报过名字」；
//  开场提示据此把「？」换成「汤姆·里德尔」，一直保持（用户「换成汤姆里德尔，一直保持包括重开」）。
//  同日用户「多一轮神秘感」：你问他是谁、他没报名字（`OracleReply.askedIdentity`），记成「问过一次」，
//  下一次请求带上（`OracleRequest.identityAsked`），他第二次被问才报名字；提示要等他真报了才换。
//  ── 2026-12-15 开场同意（上架就绪，App Store 审核准则 5.1.2(i)）──
//  还没同意把日记交给模型服务读时：翻开本子，他先手写同意书（`ConsentSettings.noticeLines`），不写开场白；
//  成页时 `commit()` 在任何识别、快照、请求之前拦下这一轮（`takeConsentRound`），按形状看你画的是不是勾。
//  画了勾 → 同意记进加密记忆，这一轮按普通一轮结束（不问他）；没画勾 → 一个请求都不发、你的字留在纸上、
//  纸上印 `.notConsented` 那句话。闸门只放这一处，不再在 provider 外面包一层：未同意的这一轮要被当成
//  「画勾的尝试」处理，只有模型知道这件事。
//  同意书书写中你落笔，不冻结（对决策 14 的唯一例外）：冻结会让同意书半截停住、这次启动再也看不全，
//  却要求你画勾表示同意。撤回走 `revokeSharingConsent()`（入口在冥想盆最后一页，2026-12-22 接上）。
//
//  2026-12-16 集成复审修两处撤回的时序洞：撤回发生在成页识别期间时，`askSoul` 发出前再看一次同意；
//  撤回发生在等回应期间时，回应照常写，压记忆那个新请求由 `SoulMemory.foldIfNeeded` 拦下。
//  落笔不冻结的例外改看 `consentNoticeOnPage`（只在同意书上纸时为 true），撤回后开场白照常被冻结。
//  第二轮复审补第三处：撤回发生在请求往返期间、回应又触发了 provider 的重问（说漏身份 / 回错语言）时，
//  重问是撤回之后的新请求。`askSoul` 把「现在还同意吗」交给 `respond(to:mayStillSend:)`，provider 重问前先问，不同意就不重问。
//
//  ── 2026-12-15 一天没写就提醒（上架就绪）──
//  `reminder`（`WritingReminder`）只在两处被调：画勾同意那一刻（`consentWasGiven`，申请通知权限）和
//  每写完一轮（`commit()` 里、同意闸门之前，把提醒往后推）。默认 nil：测试不碰系统通知。
//  放在模型里而不是界面里：「这一轮是不是真的写了一轮」只有模型知道。
//  2026-12-16 第二轮复审：推后提醒挪到同意闸门之前。原先只有已同意的轮次才推后，撤回同意后一直在写的人
//  也会在一天后收到「一天没写了」，与用户定的「一天没写才提醒」和隐私政策第 6 节不符。
//  推后只重排本机通知、没授权时什么都不做，不申请权限、不发任何东西出手机，所以没同意的轮次也可以调。
//

import Foundation
import PencilKit

/// 这一页此刻处于哪个阶段。
nonisolated enum DiaryPagePhase: Equatable, Sendable {
    /// 这一轮没有新内容可回应。
    ///
    /// 两种情况都归这里：页面一片空白，或者你把这一轮刚写的字擦掉了。
    /// 原来叫 `.blank`，2026-08-29 改名——引入「一轮」的概念之后（计划 E3e），
    /// 页面上可能还留着上一轮的字，说它「空白」是假话。
    case nothingNew

    /// 笔正在纸上。此时不做任何成页判断——你显然还在写。
    case writing

    /// 抬笔了，在等你是不是还要接着写。
    case waiting

    /// 预告期：马上要成页了。此刻再写一笔即可取消（决策 17 要求猜错零代价可救）。
    ///
    /// **刻意不带「还剩几秒」这种每帧都在变的数据。** 原先它带了，结果每 0.1 秒
    /// 就发布一次新值，界面每秒重建十次——这正是 2026-08-29 那个「笔画写完就消失」
    /// 的头号嫌疑（详见 `DiaryPageModel` 文件头）。阶段就该是粗粒度的。
    case aboutToRespond

    /// 已成页，正在读懂这一页写了什么（识别在跑）。
    case understanding

    /// 读懂了，文字已经交给魂，在等它说话。
    ///
    /// 2026-09-01 从 `.awaitingSoul` 改名（计划 E6a）。旧名字的含义是
    /// 「魂还没接上，这一步之后真的什么都不会发生」——那在当时是实话。
    /// 现在真的会有东西发生了，所以名字必须跟着变：`askingSoul` 表示
    /// **请求已经在路上**，而不是「等一个不存在的东西」。
    case askingSoul

    /// 魂正在纸上一笔一笔写。
    case replying

    /// 魂接不上，而且**如实说出是哪一种接不上**。
    ///
    /// 带上原因而不是合成一个「失败」：三种原因的处置完全不同
    /// （没配 provider 要接后端、没读出字要重写、送不出去可以再试），
    /// 合成一个会让用户按错方向去解决。
    case soulSilent(OracleFailure)
}

extension DiaryPagePhase {
    /// 成页**已经走完**了吗（也就是分界点已经推进、这一轮真的交出去了）。
    ///
    /// 给测试用：关心「轮次怎么切」的用例只需要知道成页完成了，
    /// 不该被「这次魂回没回」的结果绑住——那是另一件事，换个 provider 就会变。
    ///
    /// **`.understanding` 刻意算 false**：那是成页**进行中**（识别还在跑、
    /// 分界点还没推进）。把它算成 true 会让测试在分界点推进之前就往下走，
    /// 于是「只读新写的笔画」这条断言拿到的是整页——这个坑本轮真踩到过一次。
    var isCommitted: Bool {
        switch self {
        case .askingSoul, .replying, .soulSilent: true
        case .nothingNew, .writing, .waiting, .aboutToRespond, .understanding: false
        }
    }
}

/// 一张翻过去的对开（计划 P7）：只剩压痕——你那一轮被纸喝下去的字、他沉下去的字、合上时印下的镜像。
nonisolated struct OldLeaf: Equatable, Sendable {
    /// 这张对开是第几张（左页页码 2n）。
    let number: Int
    let yourInk: [Polyline]
    let hisInk: [Polyline]
    let setOff: [Polyline]
}

/// 魂已经写在这一页上的那段回应。
///
/// 目前**没有生产者**：唯一能产出回应的是 Oracle，而 Oracle 属计划 E6 还没接。
/// 打断规则仍然写在这里而不是留到以后，因为这里就是它的定义位置——
/// 「用户落笔要打断什么」这件事属于页面状态，不属于渲染层。
/// 可运行的证明在 `DiaryPageView` 的 Xcode 预览里。
/// 被纸喝下去的那一轮（计划 P4，原型 drawDrink）：你成页那一刻写下的笔画，
/// 从 PencilKit 里拿出来，由 `DrinkingInkView` 一笔接一笔地画成「变细、变褐、朝书脊偏、淡下去」，
/// 喝完留一层很淡的压痕。字不会被删掉，只会沉进纸里（原型凡例第三条）。
nonisolated struct DrinkingInk: Equatable, Sendable {
    /// 这一轮的笔画（页面坐标），按书写顺序。
    let polylines: [Polyline]
    /// 朝书脊的方向：+1 往右（你写在左页）、−1 往左（你写在右页）、0 没有书脊（外屏）。
    let towardSpine: Double
    /// 从什么时候开始喝。
    let since: ContinuousClock.Instant
}

/// 沉下去的那一段回应（计划 P4，原型 drawSinking）：下一轮成页时，他上一段话变淡、变糊、
/// 朝书脊偏，然后离开这张对开、进旧页。
nonisolated struct SinkingReply: Equatable, Sendable, Identifiable {
    let id: Int
    let reply: ReplyOnPage
    let towardSpine: Double
}

/// 这一轮他在回应边上画的小画（计划 V3）：画的是哪一个、画在哪。
nonisolated struct VignetteOnPage: Equatable, Sendable {
    let label: String
    let region: PageRegion
}

nonisolated struct ReplyOnPage: Equatable, Sendable {
    let sequence: StrokeSequence
    var playback: ReplayPlayback
    /// 这段回应里小画第一笔落墨的时刻（相对起播的秒数，`ComposedReply.vignetteStartsAt`）。nil = 没有小画。
    /// 只给正在写的那段用：小画的铃音按它排。定格、打断后的副本不带它，那时铃音已经取消。
    var vignetteStartsAt: TimeInterval? = nil

    /// 此刻纸上真的有墨的地方。给占用图用（计划 E9b）。
    var drawnPolylines: [Polyline] {
        sequence.drawnPolylines(
            at: playback.elapsedSeconds(totalDuration: sequence.totalDuration)
        )
    }
}

@MainActor
@Observable
final class DiaryPageModel {
    /// 最近一次读到的手写内容（笔画几何、力度观测、书写节奏）。
    private(set) var reading: PencilStrokeReading?

    /// 最近一次识别结果。含语言可用性——「本机没有中文模型」和「认不出」必须分开。
    private(set) var recognition: HandwritingRecognition?


    private(set) var phase: DiaryPagePhase = .nothingNew

    /// 魂**正在写**的那段回应。写完或被新的一段接替后会移进 `settledReplies`。
    private(set) var reply: ReplyOnPage?

    /// 整本日记。翻页与「哪一页上有什么」都在里面（计划 E3f）。
    private(set) var book = DiaryBook()

    /// 魂在**当前页**上已经定格的那些回应。
    ///
    /// ── 为什么必须留着（2026-09-01 实测出来的 bug）──
    /// 原先只有 `reply` 一个位置，`beginReply` 直接替掉上一段，症状是
    /// 写第二轮时第一轮的回应**从纸上凭空消失了**。纸上的东西不该自己消失
    /// （决策 14 的同一个道理）。
    ///
    /// 定格时保留它当时的播放状态，而不是一律按「写完」：
    /// 被用户打断的那段就该停在半截字上（决策 14）。
    ///
    /// 已知的下一步（计划 E3g）：按决策 18，写完的笔画最终要**落定进 `PKDrawing`**，
    /// 这样用户能用系统橡皮擦掉它。卡在一个真冲突上：轮次按落笔时刻切，
    /// 而魂的笔画时刻也是「现在」，直接塞进去会让魂读到自己写的话。
    var settledReplies: [ReplyOnPage] { book.current.settledReplies }

    /// 翻到新一页时递增。界面用它触发翻页动画，也用它强制重建画布
    /// （`PKCanvasView` 要换掉整份 drawing）。
    private(set) var pageTurnCount = 0

    /// 笔是否悬在纸上。硬件不支持悬停时恒为 false（模拟器与目前的 iPhone 都不支持），
    /// 成页判断走没有悬停的那条路径，不需要兜底。
    private(set) var isPencilHovering = false

    /// 可书写区域（已扣掉页边距），由界面在知道自己多大之后告诉模型。
    ///
    /// 为什么模型自己算不出来：页边距是界面尺寸的函数（`PageAppearance.pageMargin`），
    /// 而模型不认识视图有多大。nil 表示界面还没报过尺寸，此时无法定落点。
    private(set) var writableArea: PageRegion?

    /// 已经回应过几轮。只用来给落点决策换种子，让每轮位置不同。
    private var replyRound: UInt64 = 0

    private let reader: PencilStrokeReader
    private let recognizer: HandwritingReading
    private let trigger: PageCommitTrigger
    private let oracle: OracleProvider?
    private let composer: ReplyComposer
    /// 他记得的东西（计划 K 组）。界面要读称呼（开场白）和问题（印在纸上），所以不是 private。
    let memory: SoulMemory
    /// 一天没写就提醒一次（上架就绪）。nil = 不提醒（测试默认）。
    private let reminder: WritingReminder?
    /// 冥想盆的对话历史（计划 Q1）：每一轮写上纸的回应都记一条。只给冥想盆看，从不发给模型。
    let archive: SoulArchive
    /// 默认回复语言（语言代码）：画或看不清的那一轮、又还没记住当前主要语言时用它。启动时定（见 `ReplyLanguage`）。
    private let defaultReplyLanguage: String?
    /// 回应边上小画的笔画（计划 V1）。nil 只会是打包错误（init 里 DEBUG 断言），那时一律不画。
    private let vignettes: VignetteCatalog?
    /// 下一轮离上一次画小画那一轮隔几轮（相邻为 1，`VignetteGate.decide` 的 `roundsSinceLast`）。
    /// nil = 本次启动还没画过。只在本次启动内计数：限频是怕「太频繁」，重开 App 之后再出一次不算频繁。
    private var roundsSinceVignette: Int?
    /// 这一轮他在回应边上画了什么（V3）。没画是 nil；每写上纸一轮就换掉。
    private(set) var vignette: VignetteOnPage?

    /// 最后一次抬笔的时刻，单调时钟。nil 表示笔正在纸上或还没写过。
    private var lastLift: ContinuousClock.Instant?



    /// 上一轮成页时的分界时刻（计划 E3e）。晚于它落笔的才算「这一轮新写的」。
    /// nil 表示还没成过页，整页都算这一轮。
    private var committedBoundary: Date?

    /// 阶段发布次数。仅供测试断言「等待期没有高频重建界面」——
    /// 那条断言守着 2026-08-29 的「笔画写完就消失」不再复发。
    /// 界面不读它（原先的 DEBUG 读数已删除）。
    private(set) var publishedPhaseCount = 0

    private var countdown: Task<Void, Never>?
    private var recognitionTask: Task<Void, Never>?

    init(
        reader: PencilStrokeReader = PencilStrokeReader(),
        recognizer: HandwritingReading = HandwritingRecognizer(),
        trigger: PageCommitTrigger = PageCommitTrigger(),
        oracle: OracleProvider? = DiaryPageModel.defaultOracle,
        composer: ReplyComposer = ReplyComposer(),
        memory: SoulMemory = SoulMemory(vault: nil),
        reminder: WritingReminder? = nil,
        archive: SoulArchive = SoulArchive(vault: nil),
        vignettes: VignetteCatalog? = try? VignetteCatalog.bundled(),
        defaultReplyLanguage: String? = ReplyLanguage.deviceDefault()
    ) {
        self.defaultReplyLanguage = defaultReplyLanguage
        self.reader = reader
        self.recognizer = recognizer
        self.trigger = trigger
        self.oracle = oracle
        self.composer = composer
        self.memory = memory
        self.reminder = reminder
        self.archive = archive
        self.vignettes = vignettes
        // 包里缺 Vignettes.json 是打包错误（`VignetteTests` 守着包里一定有）。DEBUG 当场停住；Release 里一律不画小画，
        // system prompt 也不带小画段（`OracleAssembly.systemPrompt`），不会出现「模型选了却画不出来」。
        if vignettes == nil { assertionFailure("── 小画（V1）── 包里读不出 Vignettes.json") }
    }

    /// 让这一页彻底停下（2026-12-15，计划 Q4「删除全部日记」）：取消成页倒计时与识别，
    /// 并让记忆与对话历史不再写盘。之后这个模型会被整个换掉；不停下的话，还在路上的那一轮会把旧东西写回去。
    func retire() {
        countdown?.cancel()
        countdown = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        memory.retire()
        archive.retire()
    }

    /// 这个构建默认用哪个魂。判断全在 `OracleAssembly` 里，这里只是转发。
    ///
    /// 四种情况：Debug 配了 key 就直连；Release 有后端主机就走自家后端（App Attest 证明 + 按 App Store 地区选主机，
    /// 计划 G）；都没有但是 DEBUG 用假的（纸上会说明是假的）；都没有且是 Release 就什么都不用，界面如实说魂接不上。
    nonisolated static var defaultOracle: OracleProvider? {
        OracleAssembly.makeProvider(device: AppAttestDeviceProof.shared, region: StoreKitRegion())
    }

    // MARK: 版式（回应写在哪）

    /// 这一轮写的字占了哪块地方（计划 E9a）。魂的回应要挨着它写。
    ///
    /// 用**这一轮**而不是整页：回应该挨着你刚写的那句话，
    /// 而不是挨着整页所有内容的外框——那个框在写满半页之后就没有意义了。
    /// 这一轮什么都没写时为 nil，落点决策会退回从可书写区域左上角写起。
    var lastRoundRegion: PageRegion? {
        PageRegion.covering(reading?.polylines ?? [])
    }

    /// 整页此刻的占用图（计划 E9b）：你写的每一笔 **加上** 魂已经写下的回应。
    ///
    /// 两者必须合起来算。只算用户笔画的话，第二段回应会压在第一段上；
    /// 只算回应的话，回应会压在你的字上。
    ///
    /// - Parameters:
    ///   - writableArea: **已扣掉页边距**的可书写区域。页边距属于界面尺寸，
    ///     模型不认识它，所以由调用方算好传进来。
    ///   - glyphSize: 字高。占用图的格子大小与预留间距都由它推出。
    ///   - includingFold: 要不要把折缝标成墙。隔着书脊写的路径传 false：那一栏本来就让开了折缝，
    ///     墙只对会跨缝的旧排法有意义；再算一遍只会让占用检查的留白在靠书脊那一侧多挡一截。
    func inkMap(writableArea: PageRegion, glyphSize: Double, includingFold: Bool = true) -> PageInkMap {
        var map = PageInkMap(
            page: writableArea,
            resolution: PageInkMap.Resolution(
                glyphHeight: glyphSize,
                lineSpacingRatio: PageAppearance.lineSpacingRatio
            )
        )
        // 当前页的全部用户笔画，不只是这一轮——之前几轮写的字同样占地方。
        map.mark(reader.read(book.current.drawing).polylines)
        // 魂自己写过的每一段也要算。标的是 `drawnPolylines`（此刻真的有墨的部分）
        // 而不是整段几何：一段被打断的回应停在半截字上，它「本来要写到的地方」
        // 其实是空白纸，用整段几何标会让后面的回应绕开一片其实空着的地方。
        for settled in settledReplies {
            map.mark(settled.drawnPolylines)
        }
        if let reply {
            map.mark(reply.drawnPolylines)
        }
        // 折缝当成一道已经有墨的墙（计划 P1，用对开包的 `foldBarrier`）：
        // 落点决策因此不会把一段话横跨在书脊上，落点规则本身一行不用改。
        // 2026-11-17 实测之前，回应会从左页一直写到右页。
        if includingFold, let fold {
            map.mark(SpreadGeometry(bounds: writableArea, fold: fold).foldBarrier(spacing: map.resolution.cellSize))
        }
        return map
    }

    /// 当前这一页要等多久才算写完。只给开发期读数用，让阈值这件事看得见。
    var commitWaitLength: TimeInterval {
        trigger.waitLength(
            rhythm: reading?.rhythm ?? .empty,
            endsWithTerminalPunctuation: PageCommitTrigger.endsWithTerminalPunctuation(recognition?.text),
            isPencilHovering: isPencilHovering
        )
    }

    // MARK: 画布事件

    /// 落笔。
    ///
    /// 这是 E3d 的触发点，也是 E3c 的取消点，两件事都必须在**落笔那一刻**发生
    /// 而不是等这一笔写完：正在写的时候纸不该有任何自己的动作。
    func strokeBegan() {
        countdown?.cancel()
        countdown = nil
        lastLift = nil
        setPhase(.writing)
        // 同意书正在纸上：不冻结、不收提示。同意书必须完整写出来，「画一个勾」那句提示也要一直在，
        // 否则半截停住、这次启动再也看不全（对决策 14 的唯一例外，见文件头）。
        // 判据是「同意书在纸上」本身，不是「还没同意 + 纸上有开场」：已同意、开场白还在写时撤回，
        // 纸上那段是开场白，落笔照常冻结它（2026-12-16 集成复审修）。
        if consentNoticeOnPage { return }
        // 开场那句提示（「在任何地方……对话」）只在你落笔之前有用（原型 wroteOnce）。
        if openingHintPoint != nil { openingHintPoint = nil }

        // E3d：新落笔立刻接管，重播停在当前进度，半截字留在页上（决策 14）。
        if let current = reply {
            reply = ReplyOnPage(
                sequence: current.sequence,
                playback: ReplayInterruption.freeze(
                    current.playback,
                    totalDuration: current.sequence.totalDuration
                )
            )
        }
    }

    /// 抬笔：读这一轮写的内容，并开始等「你是不是还要写」。
    ///
    /// 注意读的是**这一轮**而不是整页（计划 E3e）。除了避免把旧内容重复交给 Oracle，
    /// 还有一个好处：书写节奏也变成这一轮的节奏，成页阈值不会被上一轮的停顿污染。
    func strokeFinished(_ drawing: PKDrawing) {
        book.current.drawing = drawing

        let round = WritingRound.drawing(of: drawing, after: committedBoundary)
        reading = reader.read(round)

        guard reading?.isEmpty == false else {
            // 这一轮没有新笔画：页面空白，或者刚写的被橡皮擦掉了。
            // 两种情况都没有东西可回应，不该起倒计时。
            setPhase(.nothingNew)
            lastLift = nil
            countdown?.cancel()
            countdown = nil
            return
        }

        lastLift = .now
        setPhase(.waiting)
        startRecognition(of: round)
        startCountdown()
    }

    #if DEBUG
    /// 只给截图演示用（`ScreenshotDemo`，Release 里没有）：把一份程序排出来的笔迹放上画布，像你刚写下的一样。
    /// 只换画布上的笔迹，不起倒计时；要它成页，演示接着调 `strokeFinished`，从那里起走的是真路径。
    func debugPlaceHandwriting(_ drawing: PKDrawing) {
        book.current.drawing = drawing
        drawingRevision += 1
    }
    #endif

    /// 悬停状态变化。只有支持悬停的硬件会调到这里。
    func hoverChanged(_ hovering: Bool) {
        isPencilHovering = hovering
    }

    /// 界面告诉模型可书写区域有多大（已扣掉页边距）。
    ///
    /// 由界面算而不是模型算：页边距是视图尺寸的函数，模型不认识视图。
    /// 没有它就定不了落点，所以它是「魂能不能写」的前提之一。
    func pageAreaChanged(_ area: PageRegion) {
        writableArea = area
    }

    /// 折缝在哪（页面坐标）。nil 表示这块屏幕没有折缝（外屏，或还不知道姿态）。
    /// 由界面从 `SpreadGeometry.resolve` 算好传进来：模型不认识合页传感器。
    private(set) var fold: PageRegion?

    func foldChanged(_ fold: PageRegion?) {
        guard fold != self.fold else { return }   // `@Observable` 不比较新旧值，见 MEMORY 已知陷阱
        self.fold = fold
    }

    /// 对开时两页各自能写字的那一栏（计划 P3）。nil = 没有竖缝（外屏），走原来的找空位。
    /// 由界面算（它知道安全区），模型只拿来交给装配点。
    private(set) var facingColumns: FacingColumns?

    /// 合页姿态（计划 P7「姿态就是模式」）。nil = 还不知道。
    private(set) var posture: BookPosture?

    /// 姿态变了：
    /// · 合上是句号——还没交出去的字立刻交出去，他在合着的本子里接着写；
    /// · 半合着是在翻看，停笔不成页（倒计时照走，但不交）；
    /// · 从半合回到摊平，等待从现在重新算，不会一回来就把半句话交出去。
    func postureChanged(_ new: BookPosture) {
        let old = posture
        guard new != old else { return }
        posture = new
        if new != .ajar { browsing = nil }
        if new == .closed, old != nil { pressSetOff() }
        let pending = phase == .waiting || phase == .aboutToRespond
        if new.commitsPendingWritingOnEntry, old != nil, pending {
            countdown?.cancel()
            countdown = Task { [weak self] in await self?.commit() }
        } else if old == .ajar, pending {
            lastLift = .now
        }
    }

    /// 这一轮是在哪种版面上写的（成页那一刻记下）。合上本子时屏幕会换成外屏，
    /// 但他的回应要按你写字时的那张对开来排，不然会排到别的屏幕的坐标里去。
    private var writingLayout: (columns: FacingColumns?, area: PageRegion?)?

    func facingColumnsChanged(_ columns: FacingColumns?) {
        guard columns != facingColumns else { return }
        facingColumns = columns
    }

    /// 这个构建里的魂是不是在说写死的话（见 `OracleProvider.producesCannedReplies`）。
    /// 界面用它在 DEBUG 里把「这不是模型说的」写在纸上。
    var soulSaysCannedThings: Bool { oracle?.producesCannedReplies ?? false }

    /// 魂这一轮想写但纸上写不出来的字（缺笔顺数据）。
    ///
    /// 非空必须让人知道：页面上凭空少字而无人知晓是最难查的一类问题。
    private(set) var uncoveredCharacters: [Character] = []

    /// 开始逐笔写一段回应。
    ///
    /// 正式调用方将是 Oracle 接入后的回应流程（计划 E6）。在那之前只有 Xcode 预览
    /// 会调它——那是 E3d 打断规则唯一能真正跑起来的地方。
    /// 刻意不在这里造任何示例内容：假回应留在运行界面里会让 App 看起来会回应而实际不会。
    /// - Parameter vignetteStartsAt: 小画第一笔在这段里的时刻（秒）。nil = 没有小画。
    func beginReply(_ sequence: StrokeSequence, vignetteStartsAt: TimeInterval? = nil) {
        // 上一段先定格留在页上，再开始新的。漏掉这一步的后果实测过：
        // 第二段一开始写，第一段就从纸上消失了。
        settleCurrentReply()
        reply = ReplyOnPage(sequence: sequence, playback: .playing(since: .now), vignetteStartsAt: vignetteStartsAt)
    }

    /// 把当前这段回应定格，留在页上。
    ///
    /// 保留它**此刻**的进度而不是一律按「写完」：被打断的那段就该停在半截字上
    /// （决策 14）。因为「要留下来」而自己补完，等于抹掉用户打断过的痕迹。
    private func settleCurrentReply() {
        guard let current = reply else { return }

        let elapsed = current.playback.elapsedSeconds(
            totalDuration: current.sequence.totalDuration
        )
        book.current.settledReplies.append(ReplyOnPage(
            sequence: current.sequence,
            playback: .frozen(atElapsed: elapsed)
        ))
        reply = nil
    }

    // MARK: 内部

    /// 只在阶段真的变化时才发布。
    ///
    /// `@Observable` 不比较新旧值：把同一个值再写一遍，观察者照样收到变更通知，
    /// 界面照样重建一次。倒计时每 0.1 秒判断一次，其中绝大多数次结论都没变，
    /// 所以少了这道闸门就是每秒十次无意义的界面重建——2026-08-29 的笔画消失
    /// 就是这么来的。
    private func setPhase(_ next: DiaryPagePhase) {
        guard phase != next else { return }
        phase = next
        publishedPhaseCount += 1
    }


    /// 等待期的识别。它的产出有两个用途：喂终止标点加速信号，以及让开发期读数
    /// 能立刻看到认出了什么。上一次没跑完就取消，避免识别任务越积越多。
    private func startRecognition(of drawing: PKDrawing) {
        recognitionTask?.cancel()
        recognitionTask = Task { [weak self, recognizer] in
            let result = await recognizer.recognize(drawing)
            guard !Task.isCancelled else { return }
            self?.recognition = result
        }
    }

    /// 成页倒计时。
    ///
    /// 轮询而不是「睡到点」的理由写在 `InteractionSettings.pageCommitCheckInterval`。
    /// 循环本身很薄：判断全在 `PageCommitTrigger` 里，那部分是纯函数、可单测。
    private func startCountdown() {
        countdown?.cancel()
        countdown = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let lift = self.lastLift else { return }

                // 半合着在翻看：不成页，也不给「快要回应了」的预告（计划 P7）。
                if self.posture?.allowsCommitAfterPause == false {
                    self.setPhase(.waiting)
                    try? await Task.sleep(for: InteractionSettings.pageCommitCheckInterval)
                    continue
                }

                let decision = self.trigger.decide(
                    sinceLastLift: (ContinuousClock.now - lift).inSeconds,
                    rhythm: self.reading?.rhythm ?? .empty,
                    endsWithTerminalPunctuation: PageCommitTrigger
                        .endsWithTerminalPunctuation(self.recognition?.text),
                    isPencilHovering: self.isPencilHovering
                )

                switch decision {
                case .keepWaiting:
                    self.setPhase(.waiting)
                case .aboutToCommit:
                    self.setPhase(.aboutToRespond)
                case .commit:
                    await self.commit()
                    return
                }

                do {
                    try await Task.sleep(for: InteractionSettings.pageCommitCheckInterval)
                } catch {
                    // 只可能是被取消（用户又落笔了）。取消不是错误，安静退出。
                    return
                }
            }
        }
    }

    #if DEBUG
    /// 开发期的一行识别结果。**只在 DEBUG 编译进来。**
    ///
    /// ── 这是对「日志不记日记内容」的一次刻意破例，理由要说清 ──
    /// `AGENTS.md` 要求生产日志不出现日记内容，这条规则不变——所以它包在 `#if DEBUG` 里，
    /// release 构建里连这行代码都不存在。
    ///
    /// 为什么非要有它：**不看识别出来的文字，就无法判断识别到底对不对。**
    /// 上一轮把页脚读数删掉之后，用户在 iPadOS 27 模拟器上写了「你好」，
    /// 而我们没有任何办法知道它被认成了什么。而这恰恰是整个输入端最要紧的未知：
    /// 缺中文模型时识别器不返回空，它会吐出一串看起来正常的垃圾（实测「你好」→ `15.47`）。
    /// 没有这一行，那种失败是完全无声的。
    ///
    /// 使用约定：只在自己的模拟器/开发机上写测试内容时看它。
    /// 真实日记内容不该出现在任何日志里，包括 DEBUG。
    private func debugRecognitionLine() -> String {
        guard let recognition else { return "识别：还没有结果" }

        let availability = recognition.availability
        guard availability.systemProvidesRecognition else {
            return "识别：这台系统没有手写识别 API（需要 iOS \(HandwritingRecognizer.requiredSystemVersion)）"
        }

        let active = describe(availability.active)
        let missing = describe(availability.unavailable)
        guard availability.isUsable else {
            return "识别：不可用——本机没有任何请求语言的模型（缺 \(missing)）"
        }
        guard let text = recognition.text, recognition.hasText else {
            return "识别：可用[\(active)] 缺失[\(missing)]　但这一轮没认出内容"
        }
        return "识别：可用[\(active)] 缺失[\(missing)]　认出「\(text.replacingOccurrences(of: "\n", with: "⏎"))」"
    }

    private func describe(_ languages: [Locale.Language]) -> String {
        languages.isEmpty ? "—" : languages.map(\.minimalIdentifier).joined(separator: ",")
    }
    #endif

    /// 成页：这一轮收下了。
    ///
    /// 为什么要重新识别一次而不是复用等待期那次结果：等待期的识别可能还在跑，
    /// 也可能只覆盖到倒数第二笔。收下的文字必须是这一轮的最终内容。
    ///
    /// 识别范围是**这一轮**，不是整页（计划 E3e）。
    private func commit() async {
        let drawing = book.current.drawing

        let round = WritingRound.drawing(of: drawing, after: committedBoundary)
        // 这一轮空了（成页判断跑完之前被擦干净）就直接说没有新内容，
        // 不去识别一张空图、更不能把上一轮的内容当成新的交出去。
        guard !round.strokes.isEmpty else {
            setPhase(.nothingNew)
            return
        }

        // 你真的写了一轮：把「一天没写」的提醒往后推（只重排本机通知，不申请权限、不发任何东西）。
        // 放在同意闸门之前：撤回同意后照常在写的人也是「今天写了」，不该收到「一天没写了」。
        Task { [reminder] in await reminder?.userWrote() }
        // 同意的闸门（审核准则 5.1.2(i)）：必须在任何识别、快照、请求之前。还没同意，这一轮只看是不是勾。
        guard memory.hasSharingConsent else {
            takeConsentRound(round, drawing: drawing)
            return
        }

        setPhase(.understanding)
        recognitionTask?.cancel()
        writingLayout = (facingColumns, writableArea)
        // 他上一段沉下去、你这一轮被纸喝下去（计划 P4）。开场白也一样沉下去（原型 greetingGhost）。
        beginNewRound(round: round, previousBoundary: committedBoundary)

        // 这一轮画成图（R3 发给模型看；R2 交给 Vision 读）。先画再识别：画图在主线程、很快。
        let snapshot = HandwritingSnapshot.render(round)
        let started = ContinuousClock.now
        recognition = await recognizer.recognizeCarefully(round)
        let systemSeconds = (ContinuousClock.now - started).inSeconds
        // 系统识别没读出来，再让 Vision 读同一张图（R2）。两者都只作给模型的参考。
        var visionText: String?
        if recognition?.hasText != true, let snapshot {
            visionText = await HandwritingSnapshot.readWithVision(snapshot.cgImage)
        }

        // 推进分界点：此刻页面上的所有笔画都算「已经交出去过」。
        // 用整页的最晚时刻而不是这一轮的，这样即使中途有笔画顺序异常也不会重复交。
        committedBoundary = WritingRound.boundary(of: drawing) ?? committedBoundary

        // 识别的时候你又落笔了：这一轮不问他（识别结果也不作数，被取消的 Vision 会读成「无」）。
        guard !abandonedByNewWriting() else { return }

        #if DEBUG
        // 计划 A10：把这一轮的真人笔迹量成数字，打进控制台。
        // 只在 DEBUG：这是开发期的量尺，不是产品功能。
        // 输出格式见 `CalibrationReport.summary`，可以直接贴进对话里对照当前配置。
        print(HandwritingCalibration.analyze(PenTraceReader().read(round)).summary)
        print(debugRecognitionLine())
        #endif

        // 他看的不只是字，还有你下笔的样子：写得急不急、中间停了多久、是不是只点了一下。
        // 这些只来自笔画的几何与时间，不含任何文字；量不出来（比如没有时间戳）时是 nil，请求里就不带这一行。
        let manner = WritingManner.observe(
            PenTraceReader().read(round),
            glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints,
            thresholds: BookFeel.writingManner
        )
        let deviceText = recognition?.hasText == true ? recognition?.text : visionText
        #if DEBUG
        diagnosis = RoundDiagnosis(
            strokes: round.strokes.count,
            systemText: recognition?.text,
            systemSeconds: systemSeconds,
            visionText: visionText,
            imageBytes: snapshot?.png.count,
            activeLanguages: recognition?.availability.active.map(\.minimalIdentifier) ?? [],
            heard: nil
        )
        Self.saveDiagnosticImage(snapshot?.png, round: roundsCommitted)
        print("── 识别（R0）── \(diagnosis?.line ?? "")")
        #endif
        await askSoul(strokeCount: round.strokes.count, manner: manner, deviceText: deviceText, handwriting: snapshot?.png)
    }

    // MARK: 识别诊断（R0，只在 DEBUG）

    #if DEBUG
    /// 这一轮识别的经过。只在 DEBUG 构建里存在：它带着识别出的文字，属日记内容
    /// （同决策 56 的刻意破例：不看识别出来的字就无法判断识别对不对）。纸角会印出 `line`。
    struct RoundDiagnosis: Equatable {
        let strokes: Int
        let systemText: String?
        let systemSeconds: Double
        let visionText: String?
        let imageBytes: Int?
        let activeLanguages: [String]
        var heard: String?

        var line: String {
            let system = systemText.map { "「\($0)」" } ?? "无"
            let vision = visionText.map { "「\($0)」" } ?? "无"
            let image = imageBytes.map { "\($0 / 1024)KB" } ?? "无"
            let heardText = heard.map { "「\($0)」" } ?? "—"
            return "DEBUG \(strokes)笔｜系统识别\(system) \(String(format: "%.1f", systemSeconds))s｜Vision\(vision)｜图\(image)｜语言\(activeLanguages.joined(separator: ","))｜他读到\(heardText)"
        }
    }

    private(set) var diagnosis: RoundDiagnosis?

    /// 把这一轮的图存进 App 自己的文档目录（diagnostics/），只在 DEBUG。
    /// 用来在 Xcode 里下载容器、看看到底交出去的是什么样的笔迹。不上传、不进任何日志。
    /// 文件夹名和「删除全部日记」的清单共用一处（`DiaryEraser.diagnosticsFolderName`），删的时候不会漏。
    private static func saveDiagnosticImage(_ png: Data?, round: Int) {
        guard let png,
              let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent(DiaryEraser.diagnosticsFolderName, isDirectory: true)
        else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? png.write(to: folder.appendingPathComponent("round-\(round).png"))
    }
    #endif

    // MARK: 问魂（计划 E6a）

    /// 把这一轮读出来的文字交给魂，拿回一段话，装配成笔画开始写。
    ///
    /// 这里是那条链路上原先唯一空着的一环。它上游的四步（画布 → 成页 → 识别 → 切轮次）
    /// 和下游的四步（定落点 → 排版 → 手绘化 → 逐笔重播）早就通了。
    ///
    /// 每一种失败都走 `.soulSilent(原因)` 并如实显示，**绝不编一段话顶上**——
    /// 编一段的后果是用户以为魂读了他写的东西，而实际上根本没读到。
    /// - Parameters:
    ///   - deviceText: 手机自己认出的字（系统识别，读不出时是 Vision 的）。可能为 nil 或认错。
    ///   - handwriting: 这一轮笔迹的图（R3）。有图时手机没认出字也照样问：图才是他写的东西。
    private func askSoul(strokeCount: Int, manner: WritingManner?, deviceText: String?, handwriting: Data?) async {
        // 求助条的本机兜底（2026-12-22，见 `CrisisSigns`）：放在所有「不问他」的分支之前——没有 provider、
        // 断网、次数用完时模型那一行「关照」根本不会来，而这一判断不联网，认出字就能做。
        // 没同意（或撤回了）的那几轮到不了这里：那时连手机本机的识别都不做（见 `commit()` 的闸门），隐私政策第 9 条照实写了。
        let careSeenHere = CrisisSigns.found(in: deviceText)
        if careSeenHere { needsCare = true }
        // 发出去之前再看一次同意：`commit()` 开头的闸门之后还要等识别和 Vision（可能好几秒），
        // 用户在这段时间里撤回了同意，这一轮就一个字都不能发（2026-12-16 集成复审修）。
        guard memory.hasSharingConsent else {
            #if DEBUG
            print("── 同意 ── 读字的时候撤回了：这一轮不发")
            #endif
            fallSilent(.notConsented)
            return
        }
        guard let oracle else {
            // 这个构建没有配 provider。Release 当前就是这种状态，如实说。
            fallSilent(.notConfigured)
            return
        }
        let text = deviceText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty || handwriting != nil else {
            fallSilent(.nothingToSay)
            return
        }

        setPhase(.askingSoul)

        let spoken: OracleReply
        do {
            let remembered = memory.remembered
            // provider 要重问（说漏身份 / 回错语言）时先问这一句：第一次往返期间撤回了同意，就不再发第二个请求。
            spoken = try await oracle.respond(to: OracleRequest(
                text: text, strokeCount: strokeCount, manner: manner, handwriting: handwriting,
                history: remembered.turns, opening: openingSaid, name: remembered.name, summary: remembered.summary,
                identityRevealed: remembered.identityRevealed, identityAsked: remembered.identityAsked,
                // 这一轮若是画或看不清，用记住的当前主要语言回；没记住过就用默认回复语言（2026-12-16 用户定）。
                drawingLanguage: remembered.language ?? defaultReplyLanguage
            ), mayStillSend: { @MainActor [weak self] in self?.memory.hasSharingConsent ?? false })
        } catch let failure as OracleFailure {
            fallSilent(failure)
            return
        } catch {
            // 请求发出去以后你又落笔了：网络层把取消换成了 CancellationError，这一轮作废，不是失败。
            if abandonedByNewWriting() { return }
            // 非 OracleFailure 的错误也不能吞掉。带上类型名供开发期定位，
            // 但不把原始错误文本给用户看——那里面可能有端点或请求细节。
            fallSilent(.couldNotReach(detail: String(describing: type(of: error))))
            return
        }

        // 用户在等回应的时候又落笔了：这一轮作废，不要抢他正在写的位置。
        // 判据是阶段已经不是「在问魂」了（`strokeBegan` 会把它改成 `.writing`）。
        guard phase == .askingSoul else {
            #if DEBUG
            // 这条分支**静默返回**，纸上不会有任何变化。不打一行的话，
            // 「为什么没回应」在日志里完全查不到——2026-09-01 就因为这个白查了一轮。
            print("── 魂（E6a）── 回应到了，但你已经重新落笔（阶段 \(phase)），这一轮作废")
            #endif
            return
        }

        // 他读到了什么、这句话的分量、要不要关照（R3 七行回答）。读到的那句印在他那页的页脚（P9）。
        heard = spoken.heardOnPage
        // 三处任何一处说有就出：模型的「关照」、手机认出的字、模型看图读到的字（手机没认出来、模型又忘了标的那种）。
        needsCare = spoken.needsCare || careSeenHere || CrisisSigns.found(in: spoken.heard)
        // 开场白只告诉他一次：这一轮已经带过了。
        openingSaid = nil
        // 记下这一轮，下一轮他才接得上话（原型：只有读到了字的轮次才记）；攒够了就请模型压一次（K4）。
        // 他这一句报了名字：记下来，下次翻开提示里的「？」就是他的名字（2026-11-19 用户）。
        // 放在「读到了字才记这一轮」外面：他报名字这件事已经写上纸了，和这一轮记不记无关。
        // 你问了他是谁、他没报（第一次被问时人设就是这样）：记成「问过一次」，下次再问他才报。
        // 判「报了没有」看他实际说了什么，不看第几次：他第一次就报了，提示也照实换。
        if spoken.revealedIdentity {
            memory.noteIdentityRevealed()
        } else if spoken.askedIdentity {
            memory.noteIdentityAsked()
        }
        // 等回应时撤回了同意：这段回应已经收到、写在纸上和记在本机都不再往外发东西，照旧；
        // 压记忆是一个新请求，由 `SoulMemory.foldIfNeeded` 自己看同意，撤回后不发。
        // K9（2026-12-15）：画的那一轮记成「（画了：…）」，他下一轮接得上你画的东西；「看不清」那一轮不记——
        // 那不是你写的话，记了以后每一轮都会当成「他写：看不清」发出去。取舍见 `HeardOnPage` 文件头。
        if let you = spoken.heardOnPage?.forMemory {
            // 写了字的那一轮顺带记下它的语言（当前主要语言）；画的那一轮不动它。
            let language: String? = if case .words(let words) = spoken.heardOnPage { ReplyLanguage.of(words) } else { nil }
            memory.record(OracleTurn(you: you, him: spoken.text), name: spoken.name, language: language)
            Task { [memory] in await memory.foldIfNeeded(using: oracle) }
        }
        // 小画（V2）：模型只是建议，本地再拦危机轮次、清单外与限频。
        let vignetteLabel = VignetteGate.decide(
            label: spoken.vignette, needsCare: needsCare, known: Set(vignettes?.labels ?? []),
            roundsSinceLast: roundsSinceVignette, minimumRoundsBetween: VignetteLook.minimumRoundsBetween
        )
        #if DEBUG
        diagnosis?.heard = spoken.heard
        print("── 魂 ── 读到「\(spoken.heard ?? "—")」 语气 \(spoken.mood ?? "—") 关照 \(spoken.needsCare ? "是" : "否")")
        print("── 小画（V2）── 模型选「\(spoken.vignette ?? "无")」→ 画「\(vignetteLabel ?? "无")」（距上一次 \(roundsSinceVignette.map(String.init) ?? "—") 轮）")
        #endif
        let held = HeldReply(text: spoken.text, vignette: vignetteLabel,
                             turn: ArchivedTurn(date: Date(), heard: spoken.heardOnPage, him: spoken.text, topic: spoken.topic))
        // 冥想盆开着（2026-12-16 用户选 B）：请求照常发、回应照常收，但先不写——等你关上冥想盆，再当着你的面一笔一笔写。
        // 阶段留在「在问魂」：你关上以后又先落了笔，这一轮照旧作废（同上面那条判据）。
        if pensieveIsOpen {
            heldForPensieve = held
            #if DEBUG
            print("── 冥想盆 ── 回应到了，冥想盆开着，等关上再写")
            #endif
            return
        }
        await write(held)
    }

    /// 收到了、还没写上纸的一段回应（冥想盆开着时攒着）。
    private struct HeldReply {
        let text: String
        let vignette: String?
        let turn: ArchivedTurn
    }

    /// 冥想盆是不是开着（从开始吸入到完全关上为止）。界面在开始打开、完全关上时告诉这里。
    private(set) var pensieveIsOpen = false
    /// 冥想盆开着时到了的那段回应。关上时写。
    private var heldForPensieve: HeldReply?

    /// 冥想盆开始打开：之后到的回应先不写。
    func pensieveOpened() { pensieveIsOpen = true }

    /// 冥想盆完全关上了：开着时到了的回应现在写（纸已经完全露出来，看得见一笔一笔长出来）。
    func pensieveClosed() {
        pensieveIsOpen = false
        guard let held = heldForPensieve else { return }
        heldForPensieve = nil
        // 攒着的时候不会有新落笔（冥想盆盖住了纸），这里再查一次只是守住「阶段变了就作废」那条规则。
        guard phase == .askingSoul else { return }
        Task { await write(held) }
    }

    /// 写上纸；真写上了才记进冥想盆的对话历史。
    private func write(_ held: HeldReply) async {
        // 冥想盆的对话历史（Q1）：每一轮写上纸的回应都记一条，包括「看不清」那一轮——那也是对话的一部分，
        // 而且只在本机。和记忆不同，历史从不发给模型，压记忆也不删它（见 `SoulArchive` 文件头）。
        // 上纸成功之后才记（2026-12-16 converge 评审）：排版失败时纸上印的是「魂这次没能回应」，
        // 冥想盆里就不能有一条纸上从没出现过的「他回了」。
        if await writeOnPage(held.text, vignette: held.vignette) {
            archive.record(held.turn)
        }
    }

    /// 这一次翻开时他写在纸上的话。翻开后第一次问他时带上，让他知道自己已经开过口；带过就清掉。
    private var openingSaid: String?

    /// 他认出你这一轮写的是什么（七行回答的「读到」，分成字 / 画 / 看不清，R4）。新的一轮成页时清掉。
    private(set) var heard: HeardOnPage?
    /// 你可能需要真人的帮助（模型的「关照：是」，或本机的 `CrisisSigns`）。界面在纸外弹出求助条；你点「知道了」就收起。
    private(set) var needsCare = false

    func dismissCare() { needsCare = false }

    // MARK: 一轮的一生（计划 P4）

    /// 正在被喝下去、或已经喝完只剩压痕的那一轮。下一轮成页时被新的一轮换掉（旧压痕进旧页）。
    private(set) var drinking: DrinkingInk?
    /// 正在沉下去的回应。沉完（`BookFeel.Drink.duration`）就从这张对开上移走。
    private(set) var sinking: [SinkingReply] = []
    private var sinkingSerial = 0
    /// 成过几轮页。页码按它走：一个对开只放一轮（原型 drawFurniture(archive.length + 1)）。
    private(set) var roundsCommitted = 0
    /// 画布上的笔迹是第几版由模型给的（翻页、喝字都会从外面换掉整份笔迹）。见 `HandwritingCanvas.drawingRevision`。
    private(set) var drawingRevision = 0

    // MARK: 旧页与印痕（计划 P7）

    /// 翻过去的对开，旧的在前。只在内存里（跨启动保留属 P11）。
    private(set) var leaves: [OldLeaf] = []
    /// 半合着正在看哪一张旧页（`leaves` 的下标）；nil = 看的是当前这张。
    private(set) var browsing: Int?
    /// 合上时他的墨还没干，在对页印下的镜像（书脊对称）。下一轮成页时随这张对开收进旧页。
    private(set) var setOff: [Polyline] = []

    /// 半合着往回翻一张。已经是最旧的就不动。
    func browseBack() {
        guard posture == .ajar, !leaves.isEmpty else { return }
        browsing = max(0, (browsing ?? leaves.count) - 1)
    }

    /// 半合着往后翻一张；翻过最新的旧页就回到当前这张。
    func browseForward() {
        guard let index = browsing else { return }
        browsing = index + 1 < leaves.count ? index + 1 : nil
    }

    /// 合上那一刻：他的回应里还湿着的笔画，按书脊对称印到对页上（原型「墨没干就合上，会在对页印下镜像」）。
    /// 湿不湿按 `BookFeel.inkDrying` 的干燥时间算：这一笔写完到现在不到干燥时间就是湿的。
    private func pressSetOff() {
        guard let spineX = (writingLayout?.columns ?? facingColumns)?.spineX, let current = reply,
              case .playing(let since) = current.playback else { return }
        let elapsed = (ContinuousClock.now - since).inSeconds
        let timeline = InkAgeTimeline(sequence: current.sequence)
        let drawn = current.drawnPolylines
        var wet: [Polyline] = []
        for (index, line) in drawn.enumerated() where timeline.age(ofStroke: index, fraction: 1, secondsSinceStart: elapsed) < BookFeel.inkDrying.dryingTime {
            wet.append(Polyline(points: line.points.map { Point2D(x: 2 * spineX - $0.x, y: $0.y) }))
        }
        setOff += wet
        #if DEBUG
        if !wet.isEmpty { print("── 合上（P7）── \(wet.count) 笔墨还没干，印到了对页") }
        #endif
    }

    /// 这张对开是第几张：左页页码 2n、右页 2n + 1。
    var leafNumber: Int { max(1, roundsCommitted) + book.currentIndex }

    /// 成页那一刻：他上一段话沉下去，你这一轮被纸喝下去（原型 commit）。
    ///
    /// 为什么要把你的笔画从 `PKDrawing` 里拿走：PencilKit 只会原样显示笔迹，画不出「一笔一笔
    /// 变细变褐、朝书脊偏」；而且笔迹留在画布上，他对面那一栏就一直被你的字占着
    /// （2026-11-17 实测「放不下」的根源之一）。拿走以后由 `DrinkingInkView` 接着画，压痕留在纸上。
    private func beginNewRound(round: PKDrawing, previousBoundary: Date?) {
        let spineX = facingColumns?.spineX
        func direction(of polylines: [Polyline]) -> Double {
            guard let spineX, let box = PageRegion.covering(polylines) else { return 0 }
            return box.left + box.width / 2 < spineX ? 1 : -1
        }

        // ① 他上一段（含开场白、被打断停在半截的）沉下去。
        let leaving = settledReplies + (reply.map { [$0] } ?? [])
        // 上一张对开收进旧页（计划 P7：半合着可以往回翻看）：你上一轮的压痕 + 他写在上面的字 + 合上时印下的镜像。
        if drinking != nil || !leaving.isEmpty {
            leaves.append(OldLeaf(
                number: leafNumber,
                yourInk: drinking?.polylines ?? [],
                hisInk: leaving.flatMap(\.drawnPolylines),
                setOff: setOff
            ))
        }
        setOff = []
        if !leaving.isEmpty {
            var ids: [Int] = []
            for item in leaving {
                let frozen = ReplyOnPage(
                    sequence: item.sequence,
                    playback: ReplayInterruption.freeze(item.playback, totalDuration: item.sequence.totalDuration)
                )
                sinkingSerial += 1
                ids.append(sinkingSerial)
                sinking.append(SinkingReply(id: sinkingSerial, reply: frozen, towardSpine: direction(of: item.sequence.polylines)))
            }
            reply = nil
            book.current.settledReplies.removeAll()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(BookFeel.Drink.duration))
                self?.sinking.removeAll { ids.contains($0.id) }
            }
        }
        greetingOnPage = false
        consentNoticeOnPage = false
        heard = nil

        // ② 你这一轮被纸喝下去：从画布里拿出来，交给喝字的那一层。
        let polylines = reader.read(round).polylines
        drinking = DrinkingInk(polylines: polylines, towardSpine: direction(of: polylines), since: .now)
        let remaining = book.current.drawing.strokes.filter { stroke in
            guard let previousBoundary else { return false }
            return stroke.path.creationDate <= previousBoundary
        }
        book.current.drawing = PKDrawing(strokes: remaining)
        drawingRevision += 1
        roundsCommitted += 1
    }

    // MARK: 开场（计划 P6，原型 startIntro）

    /// 这次启动是否已经开过场。一次启动只开一次。
    private(set) var openingShown = false
    /// 纸上那段是开场白。第一次成页时它让开（见 `commit`）。
    private(set) var greetingOnPage = false
    /// 纸上那段是同意书（不是开场白）。只有它让落笔不冻结（见 `strokeBegan`）；第一次成页时随开场一起让开。
    private(set) var consentNoticeOnPage = false
    /// 开场那句提示的位置（中点、页面坐标）。你落笔后清掉；nil 表示不显示。
    private(set) var openingHintPoint: Point2D?

    /// 翻开本子：他先开口（不报名字，也不再替你划线）。不问模型，所以不用等网络。
    ///
    /// 「你」默认在右页（原型 present.yourSide = 'R'），所以他写在左页，和右页纸高 0.25 处齐平。
    /// 只在对开（有两页的栏位）、纸上还什么都没有的时候开场：开到一半你已经在写，就不再插一段进来。
    ///
    /// 还没同意把日记交给模型服务读时（上架就绪），他写的是同意书而不是开场白——是否先写同意书由这里决定，
    /// 人设读不出来（`lines` 为 nil）时同意书照样写。同意书不是开场白，不发给模型（`openingSaid` 为 nil）。
    /// - Parameters:
    ///   - lines: 他说的两行（`SoulPersona.Opening.lines`），中间换行。nil = 人设里没有开场白。
    ///   - spreadHeight: 整张对开的高（页面点），用来定「纸高 0.25」和「纸高一半」。
    func openBook(lines: String?, spreadHeight: Double) async {
        let asksConsent = needsSharingConsent
        guard let text = asksConsent ? ConsentSettings.noticeLines() : lines else { return }
        // 同意书只要求纸上还没有他的字，不要求「这一轮没有新内容」：你翻开就落笔的话，
        // 同意书一次都不会出现，却又不画勾就不读——那是一扇看不见门牌的门。
        guard !openingShown, let writableArea, reply == nil, settledReplies.isEmpty,
              asksConsent || phase == .nothingNew else { return }
        openingShown = true

        let opening: (composed: ComposedReply, hint: Point2D)
        do {
            opening = if let facingColumns {
                try composeSpreadOpening(text, columns: facingColumns, page: writableArea, spreadHeight: spreadHeight)
            } else {
                try composeSinglePageOpening(text, page: writableArea)
            }
        } catch {
            // 开场白只有两句、同意书在三种屏幕上都排得下（`ConsentFlowTests`），纸是空的却排不出来就是排版有 bug：
            // DEBUG 里直接停住，不悄悄跳过开场。
            assertionFailure("── 开场 ── 排不出来：\(error)")
            return
        }

        // 先让纸静一下再开口（原型 1.1 秒）。等的时候你已经落笔了，就不开场（同意书照样写，理由同上）。
        try? await Task.sleep(for: .seconds(SoulHand.Opening.delay))
        guard reply == nil, settledReplies.isEmpty, asksConsent || phase == .nothingNew else { return }
        beginReply(opening.composed.sequence)
        greetingOnPage = true
        consentNoticeOnPage = asksConsent
        openingSaid = asksConsent ? nil : text
        openingHintPoint = opening.hint
        #if DEBUG
        print("── 开场 ── 他先开口\(asksConsent ? "写同意书" : "")（\(opening.composed.sequence.strokes.count) 笔，\(String(format: "%.1f", opening.composed.sequence.totalDuration)) 秒）")
        #endif
    }

    // MARK: 开场同意（上架就绪，审核准则 5.1.2(i)）

    /// 还没同意把日记交给模型服务读。true 时一个请求都不发，翻开本子他先写同意书。
    var needsSharingConsent: Bool { !memory.hasSharingConsent }

    /// 撤回同意（冥想盆最后一页的「撤回同意」调它）。
    ///
    /// 调它之后：下一轮起不再发任何请求（不识别、不画快照、不问他），纸上印 `.notConsented` 那句话；
    /// 在纸上再画一个勾就重新同意。下次翻开本子会重新写同意书。立刻存进加密记忆。
    ///
    /// 撤回时请求已经在路上（他正在想）：那一个请求收不回来，回应到了照常写在纸上；
    /// 但之后什么都不再发——正在读字的那一轮在 `askSoul` 发出前被拦下，provider 的重问在 `respond(to:mayStillSend:)`
    /// 里被拦下（不重问，用第一次的结果收尾），压记忆在 `SoulMemory.foldIfNeeded` 里被拦下。
    /// 不取消在途请求：取消了纸上就少一段他已经写好的回应，那是看得见的行为变化，留给用户定。
    /// 已经排好的「一天没写」提醒不取消（本机通知，不发任何东西出手机），之后每写一轮照常往后推，隐私政策第 6 节写明。
    func revokeSharingConsent() {
        memory.revokeSharingConsent()
        #if DEBUG
        print("── 同意 ── 撤回了，之后一个请求都不发")
        #endif
    }

    /// 还没同意时成页的这一轮：只按形状看是不是一个勾（`ConsentMark`），其余什么都不做。
    ///
    /// 这条路径**不调 recognizeCarefully、不画快照、不读 Vision、不碰 oracle**：同意之前什么都不许离开手机。
    /// （等待期 `strokeFinished` 里的端侧识别照旧跑，它只喂停笔判断，不出手机。）
    private func takeConsentRound(_ round: PKDrawing, drawing: PKDrawing) {
        recognitionTask?.cancel()
        let shape = ConsentMark.classify(
            reader.read(round).polylines,
            glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints,
            thresholds: ConsentSettings.mark
        )
        guard shape == .check else {
            // 不是勾：你的字不拿走（留在纸上），下一轮只看新画的笔。纸上如实说他为什么不读。
            committedBoundary = WritingRound.boundary(of: drawing) ?? committedBoundary
            #if DEBUG
            print("── 同意 ── 这一轮判成了 \(shape)，不是勾：不读、不发")
            #endif
            fallSilent(.notConsented)
            return
        }
        memory.grantSharingConsent(at: Date())
        // 画了勾：这一轮按普通一轮结束——勾被纸喝下去，同意书沉下去；只是不问他。
        writingLayout = (facingColumns, writableArea)
        beginNewRound(round: round, previousBoundary: committedBoundary)
        committedBoundary = WritingRound.boundary(of: drawing) ?? committedBoundary
        openingHintPoint = nil
        setPhase(.nothingNew)
        #if DEBUG
        print("── 同意 ── 画了勾，记下了")
        #endif
        consentWasGiven()
    }

    /// 用户刚刚画勾同意的那一刻：用系统弹窗申请一次通知权限（拒绝过就不再问，规则在 `WritingReminder`）。
    private func consentWasGiven() {
        Task { [reminder] in await reminder?.consentGiven() }
    }

    /// 摊开的对开：他写在左页、和右页纸高 0.25 齐平（原型 startIntro）；提示在右页纸高一半往下一点。
    ///
    /// 原型在这里还替你在右页划一道线，2026-11-19 用户要求取消，所以只写字、不画线；
    /// 提示留在原来线下的位置（`SoulHand.Opening` 里写了这些值从那道线怎么推出来）。
    private func composeSpreadOpening(
        _ lines: String, columns: FacingColumns, page: PageRegion, spreadHeight: Double
    ) throws -> (composed: ComposedReply, hint: Point2D) {
        let unit = PaperLook.pointsPerPrototypeUnit
        let o = SoulHand.Opening.self
        let anchor = PageRegion(left: columns.trailing.left, top: spreadHeight * o.anchorTopOfHeight, width: 1, height: 1)
        let foldRight = fold?.right ?? (columns.spineX + PaperLook.foldWidthPoints / 2)
        let composed = try composer.composeAcrossSpine(
            lines, facing: anchor, columns: columns,
            on: inkMap(writableArea: page, glyphSize: HandwritingFeel.referenceGlyphHeightInPoints, includingFold: false),
            seed: HandwritingFeel.defaultSeed
        )
        let hint = Point2D(x: foldRight + o.hintCenterFromFold * unit, y: spreadHeight * o.hintMidlineOfHeight + o.hintBelowMidline * unit)
        return (composed, hint)
    }

    /// 外屏只有一页（计划 S6）：他的两句写在页顶，下面隔一段（留给你写称呼）是那句印刷体提示，横向居中。
    /// 提示要是落到纸外，就报放不下，不把它印在看不见的地方。
    private func composeSinglePageOpening(_ lines: String, page: PageRegion) throws -> (composed: ComposedReply, hint: Point2D) {
        let unit = PaperLook.pointsPerPrototypeUnit
        let o = SoulHand.Opening.self
        let map = inkMap(writableArea: page, glyphSize: HandwritingFeel.referenceGlyphHeightInPoints)
        let composed = try composer.composeOnSinglePage(lines, below: nil, page: page, on: map, seed: HandwritingFeel.defaultSeed)
        let hint = Point2D(x: page.left + page.width / 2, y: composed.placement.region.bottom + o.singlePageHintBelowText * unit)
        guard hint.y < page.bottom else {
            throw ReplyPlacementFailure.noRoomOnThisPage
        }
        return (composed, hint)
    }

    /// 把魂说的话装配成笔画并开始逐笔写。
    /// - Parameter vignetteLabel: 已经过门控的小画标签（V2）。nil = 这一轮不画。
    /// - Returns: 真的开始往纸上写了（含翻页后写）就是 true；落不了笔、已如实报失败时是 false。
    private func writeOnPage(_ text: String, vignette vignetteLabel: String? = nil) async -> Bool {
        guard let writableArea = writingLayout?.area ?? writableArea else {
            // 界面还没报过尺寸，定不了落点。这属于接线错误而不是运行时状况，
            // 所以如实报「送不出去」而不是硬用一个猜的页面大小——
            // 猜出来的落点会把回应画到纸外。
            fallSilent(.couldNotReach(detail: "页面尺寸未知"))
            return false
        }

        // 字号：用配置里的参考字高。E9c 的估算已经能跑但实测偏 2–2.5 倍，
        // 刻意不接（见 `ReplyComposer` 文件头）。
        let glyphSize = HandwritingFeel.referenceGlyphHeightInPoints

        do {
            // 每轮换种子，落点与手抖才会变。同一轮内重算得到同一结果。
            let composed = try composeReply(
                text, facing: lastRoundRegion, writableArea: writableArea, glyphSize: glyphSize,
                seed: HandwritingFeel.defaultSeed &+ replyRound,
                vignette: vignetteLabel.flatMap { vignettes?.drawing(for: $0) }
            )
            replyRound &+= 1
            uncoveredCharacters = composed.uncoveredCharacters
            noteVignette(vignetteLabel, in: composed)
            beginReply(composed.sequence, vignetteStartsAt: composed.vignetteStartsAt)
            setPhase(.replying)

            #if DEBUG
            // 成功也要打一行。
            //
            // 理由是 2026-09-01 那次白查出来的：**成功和「渲染层没画出来」在纸上
            // 长得一模一样**（都是一片空白）。没有这一行就分不清「魂没说话」和
            // 「魂说了但没画出来」，而两者的修法完全不同。
            // 只在 DEBUG：它带着回应的文字，属日记内容（同 `debugRecognitionLine`
            // 那次刻意破例，release 构建里这段代码不存在）。
            print("""
            ── 魂（计划 E6a）──
            这段话：「\(text)」（\(text.count) 字，逐笔约 \(String(format: "%.1f", composed.sequence.totalDuration)) 秒）
            落在：\(describe(composed.placement.slot))　行宽 \(Int(composed.placement.lineWidth)) 点
            占地：左 \(Int(composed.placement.region.left)) 上 \(Int(composed.placement.region.top)) \
            宽 \(Int(composed.placement.region.width)) 高 \(Int(composed.placement.region.height))
            笔画：\(composed.sequence.strokes.count) 笔　→ 已交给渲染层开始写
            \(composed.uncoveredCharacters.isEmpty ? "" : "⚠️ 写不出来的字：\(String(composed.uncoveredCharacters))")
            """)
            #endif
            return true
        } catch ReplyPlacementFailure.noRoomOnThisPage {
            // 这一页放不下了 → 翻页，在新的一页上写（计划 E3f，决策 33）。
            //
            // 翻页的判据就是这里：**落点决策找不到空位**。
            // 不用「occupancy 超过百分之几」那种判据——真正要紧的不是纸上有多少墨，
            // 而是「这段话还放得下吗」，而一段 30 字和一段 3 字的回应对空间的要求差很多。
            return await turnPageAndWrite(text)
        } catch {
            fallSilent(.couldNotReach(detail: String(describing: error)))
            return false
        }
    }

    /// 翻到新一页，在那一页上写这段回应（计划 E3f）。
    ///
    /// 只试一次就翻一次页。**不循环重试**：如果一段回应在一张全新的空白纸上
    /// 都放不下，那它长得离谱，翻一百页也一样——循环只会翻出一叠空白页。
    /// 那种情况如实报错。
    /// - Returns: 在新的一页上开始写了就是 true；新页上也落不了笔（已如实报）是 false。
    private func turnPageAndWrite(_ text: String) async -> Bool {
        // 当前这段（如果有）先定格在旧页上，别跟着翻过去。
        settleCurrentReply()

        // 你这一轮的字在哪一页：翻页之后它留在旧页上，但他仍然按它选对面那一栏（计划 P3）。
        let writing = lastRoundRegion
        book.turnToNextPage()
        pageTurnCount += 1
        drawingRevision += 1
        // 新的一页上没有「这一轮写的字」可以挨着，也没有已收下的分界点可言。
        // 分界点推进到现在：新页从零开始。
        committedBoundary = Date()
        reading = nil

        #if DEBUG
        print("── 翻页（计划 E3f）── 这一页放不下了，翻到第 \(book.currentIndex + 1) 页")
        #endif

        guard let writableArea = writingLayout?.area ?? writableArea else {
            fallSilent(.couldNotReach(detail: "页面尺寸未知"))
            return false
        }
        let glyphSize = HandwritingFeel.referenceGlyphHeightInPoints

        do {
            let composed = try composeReply(
                text, facing: writing, writableArea: writableArea, glyphSize: glyphSize,
                seed: HandwritingFeel.defaultSeed &+ replyRound,
                // 新页是空的，旧排法没有可挨着的字，从可书写区域左上角写起。
                fallbackAfter: .some(nil)
            )
            replyRound &+= 1
            uncoveredCharacters = composed.uncoveredCharacters
            // 翻页这条路不带小画（V3）：它本来就是挤不下的那一轮，不再往新页上添东西。
            noteVignette(nil, in: composed)
            beginReply(composed.sequence)
            setPhase(.replying)
            return true
        } catch {
            // 一张空白纸都放不下，说明这段话长得离谱。如实报，不再翻页。
            fallSilent(.couldNotReach(detail: "翻到新一页也放不下这段回应：\(error)"))
            return false
        }
    }

    /// 装配一段回应：对开时先隔着书脊写在你对面（计划 P3，原型）；没有对开（外屏）、
    /// 或者那一栏已经有字（P4 之前上一轮的回应还留在页上），退回原来的找空位，不压在别的字上。
    /// - Parameters:
    ///   - fallbackAfter: 退回旧排法时挨着哪块字。默认就是 `writing`。
    ///   - vignette: 回应边上的小画（V3）。只有按栏写的两条路带它；退回旧排法就不画。
    private func composeReply(
        _ text: String, facing writing: PageRegion?, writableArea: PageRegion, glyphSize: Double,
        seed: UInt64, fallbackAfter: PageRegion?? = .none, vignette: UnitDrawing? = nil
    ) throws -> ComposedReply {
        // 按你写字时那张版面排（合上本子时屏幕已经换了，见 `writingLayout`）。
        let facingColumns = writingLayout.map { $0.columns } ?? self.facingColumns
        if let facingColumns, let writing {
            do {
                return try composer.composeAcrossSpine(
                    text, facing: writing, columns: facingColumns,
                    on: inkMap(writableArea: writableArea, glyphSize: glyphSize, includingFold: false), seed: seed,
                    vignette: vignette
                )
            } catch {
                #if DEBUG
                print("── 魂 ── 隔着书脊放不下（\(error)），退回找空位")
                #endif
            }
        } else if facingColumns == nil {
            // 只有一页（合上用外屏）：同一套按长短挑字号的排法，写在你那句下面或页顶（2026-11-17）。
            do {
                return try composer.composeOnSinglePage(
                    text, below: writing, page: writableArea,
                    on: inkMap(writableArea: writableArea, glyphSize: glyphSize), seed: seed, vignette: vignette
                )
            } catch {
                #if DEBUG
                print("── 魂 ── 外屏这一页放不下（\(error)），退回找空位")
                #endif
            }
        }
        return try composer.compose(
            text,
            glyphSize: glyphSize,
            lineSpacingRatio: PageAppearance.lineSpacingRatio,
            after: fallbackAfter ?? writing,
            on: inkMap(writableArea: writableArea, glyphSize: glyphSize),
            seed: seed
        )
    }

    /// 记下这一轮写上纸的回应画没画小画，推进限频计数（V2）。
    /// 画成了才归位（下一轮离它 1 轮）；没要、或者旁边放不下没画成，都只往后数一轮——没画成的不占名额。
    private func noteVignette(_ label: String?, in composed: ComposedReply) {
        if let label, let region = composed.vignetteRegion {
            vignette = VignetteOnPage(label: label, region: region)
            roundsSinceVignette = 1
        } else {
            vignette = nil
            roundsSinceVignette = roundsSinceVignette.map { $0 + 1 }
        }
    }

    /// 这一轮是不是被你新落的笔取消了。
    ///
    /// 成页跑在倒计时那个 Task 里（`startCountdown`），落笔（`strokeBegan`）会取消它。
    /// 取消不是失败：不许在纸上说「没能送出去」，也不许把阶段从「在写」改掉——
    /// 2026-11-19 真机：识别一半时你又写了，Vision 被取消、请求立刻被取消，纸上却印了「没能把你写的话送出去」。
    /// 和「回应到了但你已经重新落笔」（`askSoul` 里看阶段的那条）是同一种作废，只是发生得更早。
    private func abandonedByNewWriting() -> Bool {
        guard Task.isCancelled else { return false }
        #if DEBUG
        print("── 魂（E6a）── 你又落笔了，这一轮不问他（阶段 \(phase)）")
        #endif
        return true
    }

    /// 魂说不出话，如实记下并显示。
    ///
    /// 收成一个方法是为了保证**每一条失败路径都会被打进日志**。
    /// 分散着写 `setPhase(.soulSilent(...))` 的话，总会漏掉某一条，
    /// 而漏掉的那条恰好就是查不出来的那次。
    private func fallSilent(_ failure: OracleFailure) {
        setPhase(.soulSilent(failure))
        #if DEBUG
        print("── 魂（计划 E6a）── 说不出话：\(failure)　纸上会显示：\(failure.sentenceForReader)")
        #endif
    }

    #if DEBUG
    private func describe(_ slot: ReplyPlacement.Slot) -> String {
        switch slot {
        case .rightOfWriting: "你那句话的右边"
        case .belowWriting: "你那句话的下方"
        case .scanned: "扫描出来的空位（右边和下方都放不下）"
        case .startOfPage: "可书写区域左上角（这一轮没有可挨着的字）"
        case .acrossSpine: "隔着书脊，你对面那页（和你那句齐平）"
        case .singlePage: "只有一页（外屏）：你那句下面或页顶"
        }
    }
    #endif
}
