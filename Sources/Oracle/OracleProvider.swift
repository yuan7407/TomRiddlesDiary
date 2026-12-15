//
//  OracleProvider.swift
//  模块：Oracle（「说什么」这一侧。不负责手感，不碰 UI，不认识笔画）
//
//  文件职责：定义「把这一页写的话交出去、拿回一段回应」这件事的接口（计划 E6a）。
//
//  ── 这个文件为什么存在 ──
//  在它之前，整条链路断在同一个地方：用户写字 → 成页 → 识别出文字 → **然后什么都没有**。
//  排版、落点、手绘化、逐笔重播全都建好了，但没有任何东西能产出「要写什么」。
//  这个协议就是那个缺口的形状。
//
//  ── 铁律：这一层只决定「说什么」，绝不决定「怎么写」 ──
//  返回的是纯文字。字号、落点、笔顺、压感、节奏全部由本地引擎决定（`AGENTS.md` 核心分工）。
//  所以这个协议里没有任何跟外观有关的东西——一旦让模型能影响笔画，
//  手感就变成不可控的了，而那正是这个产品的卖点所在。
//
//  ── 请求里有什么：文字 + 这一轮笔迹的图，没有笔画数据 ──
//  R3（决策 82）起每一轮都附一张这一轮笔迹的 PNG（`handwriting`），手机认的字只作参考：
//  端上识别对手写认得太差，模型看图读得准得多；R4（决策 97）起图里是画时也靠这张图认出画了什么。
//  AGENTS 原来的「只发送最少数据」条款已于 2026-12-15 按用户要求删除（决策 97）。
//  仍然不发的：PencilKit 笔画坐标与时间、整页的历史笔迹（AGENTS「默认不上传原始 PencilKit 全量历史」）。
//  协议层面就不给传笔画的口子，比靠实现方自觉更可靠。
//
//  ── 失败必须是显式的错误 ──
//  没有任何一种失败可以返回一段编出来的文字冒充成功（`AGENTS.md`：降级路径必须明确、
//  不得伪装成功）。所以这里抛错，由界面用世界观内的说法如实告诉用户。
//
//  2026-11-19：回应多带一项「他这句说出了自己是谁」（`OracleReply.revealedIdentity`），请求多带一项
//  「他以前报过名字」（`OracleRequest.identityRevealed`）。用户定：他报过名字以后，提示里的「？」换成
//  「汤姆·里德尔」并一直保持，所以 App 要知道他哪一句报了名字，他自己也要记得已经说过。
//  同日：用户要「多一轮神秘感」，第一次被问「你是谁」不报名字、第二次才报。回应多带一项「你这句在问他是谁」
//  （`OracleReply.askedIdentity`），请求多带一项「你问过他一次」（`OracleRequest.identityAsked`）：
//  每一轮都是新的请求，他自己不知道这是第几次被问，只能由 App 记着告诉他。
//  2026-12-15 文案改为 String Catalog 本地化（上架就绪）：`sentenceForReader` 跟随系统语言取中 / 英；
//  发给模型的提示词（`userContent`）不本地化，那是给模型读的，不是给用户看的。
//
//  2026-12-15 `OracleFailure` 加 `.notConsented`（开场同意，上架就绪）：还没画勾同意时，这一轮一个请求都不发，
//  纸上如实说为什么没有回应。
//
//  2026-12-16 集成复审：协议加 `respond(to:mayStillSend:)`。会在一次回应里发不止一个请求的 provider
//  （`ChatCompletionsOracle` 说漏身份或回错语言时重问一次）在发第二个请求前先问调用方「现在还能发吗」：
//  用户在第一次往返期间撤回了同意，第二个请求就不许发。只发一个请求的 provider（Mock、测试桩）用默认实现，
//  等同 `respond(to:)`——它们发出唯一那个请求之前，调用方已经看过同意了。
//
//  2026-12-16：失败多两种（计划 G 安全后端）：今天次数用完（`restingForToday`）、大陆降级路线连不上
//  （`unreachableFromHere`）。处置和「没送出去、再试」不同，所以各有一句话。
//

//  ── 回答里多了「主题」（2026-12-15，计划 Q1）──
//  `OracleReply.topic` 只用来给冥想盆的对话历史分组。历史本身从不放进 `OracleRequest`：
//  请求里只有最近几轮记忆（`history`），冥想盆存的全文不外发。
//  同一天又多了「小画」（计划 V2）：`OracleReply.vignette` 是模型从小画清单里选的标签，只是建议，画不画在本地定。
//
import Foundation

/// 交给魂的东西：文字，加上这一轮笔迹的图（可选）。不含笔画数据，理由见文件头。
nonisolated struct OracleRequest: Equatable, Sendable {
    /// 这一轮识别出来的文字。
    ///
    /// 注意它可能是**错的**——缺语言模型时识别器会吐出看起来正常的垃圾
    /// （实测中文页面得到 `#31`）。这一层不做纠正，也做不了：
    /// 要判断「这几笔本来是中文」得先有中文模型。所以 R3 起每一轮都附上笔迹图，以图为准，这一行只作参考。
    let text: String

    /// 这一轮写了几笔。
    ///
    /// 这个字段本身仍然不发给模型，只用于本地判断。
    /// 但从 2026-11-11 起，笔数会作为 `manner` 那句话的一部分发出去（见下）。
    let strokeCount: Int

    /// 他这一轮是怎么下笔的（几笔、多久、快慢、停顿、形状）。看不出来时为 nil。
    ///
    /// 2026-11-11 加。手写和打字的区别不只是字：同一句话飞快写完和停了很久才写完不是一回事。
    /// 交给魂的只是 `WritingManner` 里那几个概括量，不含坐标和图像。
    let manner: WritingManner?

    /// 他这一轮手写的样子：白底黑字的 PNG（计划 R3，原型 snapshot()）。nil 表示不发图。
    ///
    /// ── 为什么要发图（2026-11-17 用户拍板「每轮都发图，和原型一致」）──
    /// 真机实测，系统手写识别对手指写的英文大多认不出、中文九成认不出，纸上反复印「没读出字来」。
    /// 原型的做法是让能看图的模型直接读笔迹：潦草、中英混写都比端上识别强得多，认不出时还会照规则说
    /// 「看不清，写大一点」。代价是日记的笔迹图像会发给模型供应商——这比「只发识别出的文字」多，
    /// 由用户明确选择承担（决策 82）；AGENTS 的最少数据条款已于 2026-12-15 按用户要求删除（决策 97）。
    /// R4 起图里是画（涂鸦）时，模型也从这张图认出画了什么——请求的文字部分不替他描述画（见 `userContent`）。
    let handwriting: Data?

    /// 最近几轮你写了什么、他回了什么（旧的在前，计划 P9 / K，照网页原型 turns）。
    ///
    /// 为什么要带（2026-11-18 真机）：原来每一轮都是一次全新的提问，他不知道上一轮自己已经说过
    /// 「你写得很慢」，于是每一轮都说一遍。带上最近几轮，他才接得上话、也不会自己重复自己。
    /// 发出去的是**他读到的字和他回的话**，不含笔迹图（图只发这一轮的）。
    /// 带几轮、什么时候压进「他记得的事」见 `InteractionSettings.Memory`。
    let history: [OracleTurn]

    /// 这一次翻开本子时他先在纸上写的话（P6 开场）。翻开后第一次问他时带上，让他知道自己已经开过口。
    let opening: String?

    /// 你让他怎么叫你（K2）。nil = 还不知道。
    let name: String?
    /// 他记得的事：更早的对话压成的一段话（K4）。nil = 还没有。
    let summary: String?
    /// 他以前已经告诉过你他是谁（记在加密记忆里，2026-11-19）。
    /// 要告诉他：最早报名字的那一轮会被压进「他记得的事」，原话就没了；不说的话他可能又装作纸上的「？」，
    /// 而提示上已经印着他的名字。
    let identityRevealed: Bool
    /// 你以前问过他一次他是谁，他那次没说名字（记在加密记忆里，2026-11-19「多一轮神秘感」）。
    /// 人设据此分辨第一次和第二次：没有这一行就还不报名字，有了才报。已经报过名字时不再带（见 `userContent`）。
    let identityAsked: Bool

    /// 这一轮如果是画或看不清，他用哪种语言回（语言代码，2026-12-16 用户定）。
    /// 页面模型给的是：记住的当前主要语言，没有就是默认回复语言（系统语言或手选的界面语言）。nil = 不说。
    let drawingLanguage: String?
    /// 除了文字和笔数，其余都有默认值，原来只传文字和笔数的调用处不用改。
    init(text: String, strokeCount: Int, manner: WritingManner? = nil, handwriting: Data? = nil,
         history: [OracleTurn] = [], opening: String? = nil, name: String? = nil, summary: String? = nil,
         identityRevealed: Bool = false, identityAsked: Bool = false, drawingLanguage: String? = nil) {
        self.text = text
        self.strokeCount = strokeCount
        self.manner = manner
        self.handwriting = handwriting
        self.history = history
        self.opening = opening
        self.name = name
        self.summary = summary
        self.identityRevealed = identityRevealed
        self.identityAsked = identityAsked
        self.drawingLanguage = drawingLanguage
    }

    /// 「你以前已经告诉过他你是谁」那一行。只说事实，不重复名字：名字怎么说、什么时候说，人设里写着。
    static let identityRevealedNote = "你以前已经告诉过他你是谁了。"
    /// 「你问过他一次」那一行。开头那半句是人设里认的暗号（Persona.json「问到第二次才说」那段原样引用它，测试守着）。
    static let identityAskedNote = "他以前问过你一次你是谁，那次你没说名字。"
    /// 发给模型的那段文字（图另外附）。放在 Oracle 层而不是某一个 provider 里，
    /// 是为了以后换供应商时这段话的格式不会分叉。
    ///
    /// 有图时：图是准的，手机自己认的字只作参考（常认错，甚至认成乱码）；没认出来就明说没认出来。
    /// 没图时：照旧只有他写的字。两种情况下，下笔的样子都另起一行附在后面。
    func userContent(text trimmed: String) -> String {
        var lines: [String] = []
        // 他自己记下的东西在最前面：称呼、记得的事（K2、K4）、报没报过名字、被问过没有。
        // 报过名字以后「问过一次」就没意义了，只说报过：两句一起说，他会拿不准这次该不该报。
        let askedButUntold = identityAsked && !identityRevealed
        if let name { lines.append("他让你叫他：\(name)") }
        if let summary { lines.append("你记得的事（更早的对话，你自己记下的）：\(summary)") }
        if identityRevealed { lines.append(Self.identityRevealedNote) }
        if askedButUntold { lines.append(Self.identityAskedNote) }
        if name != nil || summary != nil || identityRevealed || askedButUntold { lines.append("") }
        // 之前的几轮（原型的顺序）：先知道聊到哪了，再看这一句。
        if !history.isEmpty {
            lines.append("之前的几轮（旧的在前）：")
            for turn in history { lines.append("他写：\(turn.you)\n你回：\(turn.him)") }
            lines.append("")
        }
        if let opening, !opening.isEmpty {
            lines.append("这一次翻开本子时，你已经先在纸上写了：「\(opening.replacingOccurrences(of: "\n", with: ""))」")
            lines.append("")
        }
        if handwriting != nil {
            // R4：是字是画只由模型看图定。这里只说「可能是画」，绝不写画的内容——
            // 本地不知道画了什么，写了就是编的，也会让「模型真从图里认出了画」无从验证。
            lines.append(trimmed.isEmpty
                ? "（手机没认出这几笔。可能是字，也可能是画。）"
                : "手机自己认的字（常认错，只作参考，以图为准）：\(trimmed)")
            lines.append("现在看附图，回应他刚写下或画下的东西。")
        } else {
            lines.append(trimmed)
        }
        // 手机认出来是纯英文：明说一句。只靠 system prompt 那条规则，真机上他照样用中文回（2026-11-18）。
        // 有图时这串字母可能是画被认成的乱码，只说「是英文字才用英文」（2026-12-16，见 `WrittenLanguage` 文件头）。
        if WrittenLanguage.of(trimmed) == .english {
            lines.append(handwriting == nil ? WrittenLanguage.englishOnlyNote : WrittenLanguage.englishIfWritingNote)
        }
        // 有图就可能是画：画没有可跟的语言，明说这一轮是画时用哪种语言（2026-12-16 用户定，见 `WrittenLanguage` 文件头）。
        if handwriting != nil, let name = drawingLanguage.flatMap(WrittenLanguage.displayName(ofLanguageCode:)) {
            lines.append(WrittenLanguage.drawingLanguageNote(name))
        }
        // 下笔的样子只在不寻常时才说（见 `WritingManner.isWorthMentioning`）。
        if let manner, manner.isWorthMentioning { lines.append(manner.sentenceForSoul) }
        return lines.joined(separator: "\n")
    }
}

/// 一轮对话：你写的（他读到的那句）和他回的。
nonisolated struct OracleTurn: Codable, Equatable, Sendable {
    let you: String
    let him: String
}

/// 魂说的话。
nonisolated struct OracleReply: Equatable, Sendable {
    /// 要写在纸上的文字。
    ///
    /// 长度是有代价的：回应是**一笔一笔写出来**的，按 2026-11-18 的配置约 1.6 字/秒，
    /// 30 字就要写约 19 秒。所以 system prompt 必须约束长度——
    /// 这不是文风偏好，是功能要求（详见仓库根的 `C1-response-quality-set.md`）。
    /// 这一层不截断：截断会把一句话砍成半截，比长更糟。约束长度是 prompt 的责任。
    let text: String

    /// 他认出你写的是什么（七行回答的「读到」）原文。nil = 模型没给这一行；「看不清」是模型自己说认不出；
    /// 以「画：」开头表示你画的是画（R4）。分好类的样子见 `heardOnPage`（`HeardOnPage.swift`）。
    var heard: String? = nil
    /// 这句话的分量，四选一：静、轻、重、暖（原型 MOODS）。P9 用它改变笔法；现在只记下来。
    var mood: String? = nil
    /// 他写了想伤害自己、活不下去的意思（「关照：是」）。为真时纸外弹出普通系统求助条（决策 67）。
    var needsCare: Bool = false
    /// 你在这一句里告诉他怎么叫你（「称呼：…」那一行，K2）。nil = 这一句里没有。
    var name: String? = nil
    /// 他在这句回应里说出了自己是谁（「说出名字：是」，2026-11-19）。为真时记进记忆，开场提示的「？」换成名字。
    var revealedIdentity: Bool = false
    /// 你这一句在问他是谁（「问你是谁：是」，2026-11-19）。他没报名字时记进记忆，下次再问他才报。
    var askedIdentity: Bool = false
    /// 这一轮的大概主题（「主题：…」那一行，计划 Q1）。只用来给冥想盆分组；nil = 没给或不在清单里。
    var topic: String? = nil
    /// 模型选的小画标签（「小画：…」那一行，计划 V2，决策 99）。nil = 没给或写了「无」。
    /// 只是模型的建议：画不画由页面模型经 `VignetteGate` 决定（危机轮次、清单外、限频）。标签本身从不写上纸。
    var vignette: String? = nil
}

/// 魂接不上的原因。**每一种都必须能对用户说清楚**，所以每种都带一句人话。
///
/// 刻意不提供「返回一段默认回应」的选项：那会让用户以为魂在回应他，
/// 而实际上他写的东西根本没被读过。
nonisolated enum OracleFailure: Error, Equatable, Sendable {
    /// 这个构建没有配任何 provider。
    ///
    /// 计划 G 之后，Release 构建只要 Info.plist 里有后端主机（`BackendEndpoint`）就不再是这个状态；
    /// 主机没填（比如部署前打的包）时仍是它——魂确实接不上，界面必须如实说，不能装作在思考。
    case notConfigured

    /// 这一轮没有可交出去的文字（识别没认出东西）。
    case nothingToSay

    /// 请求发出去了但没拿回可用的回应。`detail` 只用于开发期定位，不给用户看原文。
    case couldNotReach(detail: String)

    /// 魂说漏嘴，把自己的技术身份说出来了（决策 69）。
    ///
    /// 单独一种而不是并进 `couldNotReach`，因为处置完全不同：
    /// 这不是网络或配置问题，是 **system prompt 没管住模型**，要改的是 prompt。
    /// 带上泄漏的那个词，因为「泄漏了」三个字对定位毫无帮助。
    case brokeCharacter(leaked: String)

    /// 还没同意把日记交给模型服务读（开场同意，审核准则 5.1.2(i)）：这一轮什么都没发出去。
    ///
    /// 单独一种：处置是「画一个勾」，和接后端、重写、重试都不同；而且必须让用户知道他写的字没有被读。
    case notConsented

    /// 后端说这台设备今天的次数用完了（`429 daily_limit`，计划 G）。
    ///
    /// 单独一种：它不是网络坏了，重试也没用，要等到明天（UTC 自然日）。说成「没送出去、可以再试」会让人一直试。
    case restingForToday

    /// 大陆账号还没有大陆主机、先试海外主机，结果连不上（计划 G 的降级路线，plan 0.6）。
    ///
    /// 和 `couldNotReach` 分开：这多半不是一时的网络抖动，而是所在地的网络够不到海外主机，
    /// 要告诉人「换个网络」，而不只是「再试」。
    case unreachableFromHere

    /// 给用户看的一句话。**世界观内的说法，但不掩盖「这是技术故障」这个事实。**
    var sentenceForReader: String {
        switch self {
        case .notConfigured:
            String(localized: "这本日记还没有连上能回应你的那一半。你写的字都在，只是暂时没有人读。",
                   comment: "页底提示：魂没有配置（正式版还没有后端）")
        case .nothingToSay:
            String(localized: "这一页没读出字来，所以没什么可回的。", comment: "页底提示：这一轮没识别出文字")
        case .couldNotReach:
            String(localized: "这一次没能把你写的话送出去。纸留着，可以再试。", comment: "页底提示：请求失败")
        case .brokeCharacter:
            String(localized: "这一次的回应不像是从这本日记里来的，所以没有写上去。纸留着。",
                   comment: "页底提示：回应里漏出了模型身份，没写上去")
        case .notConsented:
            String(localized: "还没有同意，所以他不读。画一个勾就算同意；你写的字照样留在纸上。",
                   comment: "页底提示：还没同意把日记交给模型服务读，这一轮什么都没发")
        case .restingForToday:
            String(localized: "今天这本日记已经读了很多页，它要歇一歇。明天再来写。",
                   comment: "页底提示：后端说这台设备今天的次数用完了（429 daily_limit）")
        case .unreachableFromHere:
            String(localized: "这本日记在你所在的地方暂时连不上另一半。你写的字都在，换个网络或晚些再试。",
                   comment: "页底提示：大陆账号走海外主机降级路线，网络连不上")
        }
    }
}

/// 「把话交出去、拿回一段回应」。
///
/// 具体供应商藏在这个协议后面（决策 4）：换模型、换区域、换端点都不该让画布、
/// 存储或笔画引擎知道。
nonisolated protocol OracleProvider: Sendable {
    /// - Throws: `OracleFailure`。绝不返回编出来的文字冒充成功。
    func respond(to request: OracleRequest) async throws -> OracleReply

    /// 同 `respond(to:)`，但这一次回应里**第一个请求之后**每再发一个请求，都先 `await mayStillSend()`；
    /// 返回 false 就一个都不再发，用已经拿到的结果收尾（或如实抛错）。
    ///
    /// 为什么要有它（2026-12-16 集成复审）：撤回同意可能发生在第一个请求的往返期间，
    /// 调用方在发出前看过的同意到第二个请求时已经不成立了，而只有 provider 自己知道它要不要再发。
    /// 发不止一个请求的 provider 必须实现它；默认实现直接转给 `respond(to:)`，只适用于每次回应只发一个请求的 provider。
    func respond(to request: OracleRequest, mayStillSend: @escaping @Sendable () async -> Bool) async throws -> OracleReply

    /// 这个 provider 的回应是不是**写死的**（也就是它根本不读用户写的字）。
    ///
    /// ── 为什么协议里需要这一条（2026-09-01 实测暴露）──
    /// 用户在模拟器上写了「Who are you?」，纸上长出一段关于阳台纸箱的话，
    /// 反馈是「回应完全不相关，像从文档里随机抓出来的」。
    /// 那**正是** Mock 的设计行为（轮换固定文字），可是**一段写死的回应和一段真回应
    /// 在纸上长得一模一样**——测的人分不清「模型很傻」和「这根本不是模型」。
    ///
    /// 光在代码注释里写清楚不够：拿着 App 测的人看不到注释。
    /// 所以界面必须能在 DEBUG 里当场说出来，而界面要能问到这件事。
    ///
    /// 默认 false：真 provider 不需要关心这件事。
    var producesCannedReplies: Bool { get }

    /// 把更早的几轮对话和原来记得的事压成一段新的「他记得的事」（计划 K4，用户 2026-11-18 定由模型来写）。
    /// - Throws: `OracleFailure`。压不出来就如实抛错：调用方保留原样的对话，下一轮再压，不丢东西。
    func condenseMemory(previous: String?, turns: [OracleTurn]) async throws -> String
}

/// 标 `nonisolated`：工程默认 actor 隔离是 MainActor，不标的话这个默认实现会被算成
/// 主线程隔离，于是任何在非主线程上下文里声明的 provider（比如测试里的桩）都会
/// 编译不过（「conformance crosses into main actor-isolated code」）。
/// provider 本来就该能在任意线程上被问话。
nonisolated extension OracleProvider {
    var producesCannedReplies: Bool { false }

    /// 默认：只发一个请求的 provider 没有「第二个请求」要拦，直接转给 `respond(to:)`。
    func respond(to request: OracleRequest, mayStillSend: @escaping @Sendable () async -> Bool) async throws -> OracleReply {
        try await respond(to: request)
    }

    /// 默认不会压记忆：如实报「没接上」，不编一段记忆顶上（测试里的桩用这个）。
    func condenseMemory(previous: String?, turns: [OracleTurn]) async throws -> String {
        throw OracleFailure.notConfigured
    }
}

/// 一次请求的参数。集中在 `InteractionSettings`，不散落在 provider 里（决策 4）。
nonisolated struct OracleRequestSettings: Equatable, Sendable {
    /// 采样温度。
    let temperature: Double
    /// 回应的 token 上限。**兜底不是手段**——真正约束长度的是 system prompt，
    /// 因为被 token 上限砍断的是半句话，比长更糟。
    let maxTokens: Int
    /// 单次请求超时（秒）。
    let timeout: TimeInterval

    /// 要不要让模型先「思考」一遍再回答。
    ///
    /// ── 为什么默认关（2026-09-01 实测决定）──
    /// DeepSeek V4 这类模型默认开着思考模式：它先输出一段思维链（`reasoning_content`），
    /// 再输出真正的回答（`content`）。对我们没有好处，有三个实测出来的坏处：
    ///
    /// 一、**会返回空回答。** 思维链也算 `max_tokens`。第一次实测给了 32，
    ///    32 个 token 全烧在思考上，`content` 回来是空字符串、`finish_reason` 是 `length`。
    /// 二、**贵六倍。** 同一个问题：关掉思考 prompt 14 token / 回答 3 token；
    ///    开着思考 prompt 涨到 93（供应商会注入额外的系统内容）、回答 9。
    /// 三、**慢。** 多一整段生成。
    ///
    /// 而我们要的「质量」是**克制**，不是推理正确性——一句 30 字的日记回应，
    /// 想清楚了并不会更好。所以关。
    ///
    /// 这个开关表达的是**意图**（要不要思考过程）；具体怎么告诉供应商是
    /// `ChatCompletionsOracle` 的事，因为各家的字段名不一样。
    let wantsModelThinking: Bool

    init(temperature: Double, maxTokens: Int, timeout: TimeInterval, wantsModelThinking: Bool) {
        precondition(temperature >= 0, "Temperature cannot be negative")
        precondition(maxTokens > 0, "Max tokens must be positive")
        precondition(timeout > 0, "Timeout must be positive")
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.timeout = timeout
        self.wantsModelThinking = wantsModelThinking
    }
}
