//
//  PensieveLook.swift
//  模块：Configuration（集中配置，被 Oracle 的主题解析与界面层读取，不被 StrokeEngine 依赖）
//
//  文件职责：冥想盆（计划 Q 组，2026-12-15 用户定，决策 96、98）的全部常量与文案的唯一定义处：
//  主题清单、左下角按钮的大小与位置、吸入动画、翻看页的字号与墨色、删除的按住时长、语言项与声音项。
//
//  数值从哪来：**全部未经验证**。网页原型里没有冥想盆，这些是 2026-12-15 照用户的描述（浅石盆、银白像液体又像气体、
//  点了有吸入动画、全部手绘）定的起点。验证办法统一是：看 `.agents/tasks/<运行目录>/previews/D-*.png`，
//  再在 Duo 真机上点开、关回、翻几页，太大太小、太快太慢就在这里改。
//
//  文案一律 `String(localized:)`，键就是中文原文（Xcode 默认的抽取约定），中英译文在 `Sources/Localizable.xcstrings`
//  （2026-12-16 合进上架就绪时补齐；Xcode 不会自动写回新键，`LocalizationCatalogTests` 守着两边一致）。主题标题也逐个写成字面量，见 `title(forTopic:)`。
//  英文译文里只用手写字形表有的字符（`PrototypeGlyphs`：ASCII 字母、数字和常用标点，没有弯引号），因为冥想盆里的字是一笔一笔写出来的。
//  例外：`topics` 是发给模型的协议字符串（模型从这张中文清单里选一个写回来），不本地化；显示时再按键查译文。
//
import Foundation

nonisolated enum PensieveLook {
    // MARK: 主题（待决点 D：模型每轮顺带给一个，从固定清单里选；待用户确认）

    /// 「大概主题」的固定清单。模型每轮在七行回答之后多写一行「主题：」，必须正好是其中之一（`ReadingReply.topic`）。
    /// 清单是产品选择（2026-12-15 Agent 拟，**待用户确认**）：覆盖日记里最常见的几类，粒度粗，好让分组稳定，
    /// 不会出现「雨」「下雨」「阴天」三组。每多一个主题，每轮 system prompt 多约 2–4 个 token。
    static let topics = ["日常", "心情", "身边的人", "学习与工作", "身体与睡眠", "天气", "愿望与打算", "这本日记"]
    /// 对不上清单的（含本版之前没有主题的对话）归这一节。也是 prompt 里「都不贴近写 其他」的那个词。
    static let fallbackTopic = "其他"

    /// 主题在翻看页上的标题（按键查译文；没有译文就是中文原文）。
    ///
    /// 逐个写成字面量（2026-12-16 converge 评审）：Xcode 只把 `String(localized:)` 里的**字面量**抽进 String Catalog，
    /// 原先用 `String.LocalizationValue(topic)` 拼运行时的键，这 9 个键永远不会被收进去。
    /// 改 `topics` 时这里要同步加一行，不然新主题的键抽不进 String Catalog（显示仍是中文原文，不会出错）。
    static func title(forTopic topic: String) -> String {
        switch topic {
        case "日常": String(localized: "日常")
        case "心情": String(localized: "心情")
        case "身边的人": String(localized: "身边的人")
        case "学习与工作": String(localized: "学习与工作")
        case "身体与睡眠": String(localized: "身体与睡眠")
        case "天气": String(localized: "天气")
        case "愿望与打算": String(localized: "愿望与打算")
        case "这本日记": String(localized: "这本日记")
        case "其他": String(localized: "其他")
        // 清单外的词不会走到这里（`ConversationArchive.sections` 把它们归进「其他」）；万一走到，原样显示，不编译文。
        default: topic
        }
    }

    // MARK: 左下角的按钮（决策 96：「纸上零按钮」的用户例外）

    /// 按钮边长（点）。出处：要放进 Duo 外屏最窄的页边距里（466 × 8% ≈ 37.3 点，`PageAppearance.pageMarginRatio`），
    /// 再减去离角的 4 点；且在左页页码（离书口 46 原型单位 ≈ 49 点）的左边。**低于 Apple 建议的 44 点点击区，待用户确认。**
    static let buttonSide: Double = 32
    /// 离安全区左下角多远（点）。未经验证：贴得太近怕手机壳边缘挡住，再远就挤进书写区。
    static let buttonCornerInset: Double = 4

    /// 按钮在整块屏幕坐标里的方框（纯函数，测试用同一个）。
    ///
    /// 边长取 `buttonSide` 与「页边距 − 离角距离」里小的那个：页边距随屏幕短边变（iPhone 17 竖屏 402 × 8% ≈ 32.2 点），
    /// 按钮必须整个落在页边距里，才不会和可书写区域（安全区 + 页边距，`DiaryPageView.reportPageArea`）相交。
    /// - Parameters:
    ///   - width: 整块屏幕的宽（点，含安全区）。
    ///   - height: 整块屏幕的高。
    ///   - safeLeading: 系统安全区左边。
    ///   - safeBottom: 系统安全区下边。
    static func buttonFrame(width: Double, height: Double, safeLeading: Double, safeBottom: Double) -> PageRegion {
        let margin = PageAppearance.pageMargin(for: CGSize(width: width, height: height))
        let side = max(0, min(buttonSide, margin - buttonCornerInset))
        return PageRegion(
            left: safeLeading + buttonCornerInset,
            top: height - safeBottom - buttonCornerInset - side,
            width: side,
            height: side
        )
    }

    /// 盆里银白色的「记忆」：像液体又像气体。冷一点的银灰，才在米黄的纸上看得出来（纯白在纸上看不见）。未经验证。
    static let silver = PaperTint(168, 178, 194)
    /// 银色几缕的透明度与线宽（点）。线比墨粗一点、淡一点，像雾而不是线。未经验证。
    static let silverAlpha: Double = 0.85
    static let silverLineWidth: Double = 1.6
    /// 盆和银色几缕在 `Pensieve.json` 里的采样间距（单位方框边长的比例）：够把弧画圆，又不至于让手抖变成毛刺。
    static let drawingSpacingRatio: Double = 0.02
    /// 盆按这个倍数放大来画、再整体缩回按钮大小。为什么：他的墨线是绝对宽度（约 0.5 毫米，和你的笔一样粗），
    /// 直接画在 32 点的方框里，盆身和口沿糊成一团（2026-12-15 看 D-pensieve-icon.png）；放大来画再缩小，线跟着变细、轮廓分得清。
    /// 2.5：缩回后线宽约 1.2 点，和银色几缕差不多粗。未经真机验证。
    static let iconDrawScale: Double = 2.5

    // MARK: 吸入动画（纸朝盆缩小、转、糊，银雾从盆口散满）

    /// 点开的时长与关回的时长（秒）。关回比点开快一点：出来比进去轻。未经验证。
    static let openDuration: TimeInterval = 0.9
    static let closeDuration: TimeInterval = 0.7
    /// 吸到底时纸缩成原来的几分之几、转多少度、糊多少（点）。未经验证。
    static let suctionMinimumScale: Double = 0.06
    static let suctionTurnDegrees: Double = 24
    static let suctionBlur: Double = 6
    /// 银雾：从盆口往外散的几缕。几缕、最远散到屏幕对角线的几倍、最浓多浓。未经验证。
    static let mistWisps = 14
    static let mistReach: Double = 1.1
    static let mistAlpha: Double = 0.55
    static let mistLineWidth: Double = 18
    /// 吸到底时整屏铺一层银色，浓到看不见纸（progress 的平方乘它，开头几乎看不出来）。糊多少（点）。未经验证。
    static let mistFillAlpha: Double = 0.92
    static let mistBlur: Double = 5
    /// 每一缕散多远的下限（`mistReach` 的比例，上限是 1）、弯多少（长度的比例，正负）、
    /// 吸到底时几缕淡到原来的几成、起始粗细（`mistLineWidth` 的比例，随 progress 变粗到 1.4 倍）。未经验证。
    static let mistShortestReach: Double = 0.45
    static let mistSway: Double = 0.35
    static let mistWispAlphaAtFull: Double = 0.5
    static let mistStartWidth: Double = 0.4
    /// 银雾的随机种子：固定种子 = 每次散开的样子一样（同 `PaperLook.textureSeed` 的道理）。
    static let mistSeed: UInt64 = 1945

    // MARK: 翻看页

    /// 盖在翻看页纸上的那层银色淡罩的透明度：提醒你这是盆里的记忆，不是正在写的那页。未经验证。
    static let veilAlpha: Double = 0.14
    /// 条目与标题的字高 = 这个比例 × `HandwritingFeel.referenceGlyphHeightInPoints`（9 毫米）。
    /// 翻看是读，不是写，所以比他写在纸上的字小。未经验证。
    static let entryGlyphRatio: Double = 0.55
    static let titleGlyphRatio: Double = 0.8
    /// 一条与下一条之间、一节与下一节之间多空多少（条目字高的倍数）。未经验证。
    static let entryGapInGlyphs: Double = 0.35
    static let sectionGapInGlyphs: Double = 1.0
    /// 能点的那几行（语言三项）之间多空多少：要放得下当前项下面那道墨线，手指也不会点到邻行（2026-12-15 看 D-pensieve-settings.png，
    /// 原先用条目的间隔，墨线贴着下一行）。未经验证。
    static let optionGapInGlyphs: Double = 0.8
    /// 你那句的褐墨（沉进纸里的墨）淡度。他的字是干墨。未经验证。
    static let yourInkOpacity: Double = 0.8
    /// 当前语言下面那道墨线离字底多远、比字宽多出多少（条目字高的倍数）。未经验证。
    static let underlineGapInGlyphs: Double = 0.2
    /// 那道墨线弯多少（中间往下、收尾往上，条目字高的倍数）。未经验证。
    static let underlineBendInGlyphs: Double = 0.1
    /// 能点的那几行，点击区四周比字多出多少（条目字高的倍数）。字只有约 5 毫米高，不放大手指点不准。未经验证。
    static let tapPaddingInGlyphs: Double = 0.5
    /// 排页的种子：同一份历史每次排出来一样（翻回去不会换一副笔迹）。
    static let layoutSeed: UInt64 = 98

    // MARK: 删除全部日记（两步确认）

    /// 确认页上按住「全部删掉」多久才删（秒）。按住时墨沿着字下面画出一道线，线满才删，中途松手就取消。
    /// 2 秒：长到不会误触，短到不像在罚人。未经验证。
    static let eraseHoldDuration: TimeInterval = 2
    /// 按住时长出来的那道线：离「全部删掉」字底多远（标题字高的倍数）、比笔粗几倍（让人看得清它在长）。未经验证。
    static let holdLineGapInGlyphs: Double = 0.4
    static let holdLineWidthRatio: Double = 1.5

    // MARK: 文案（中文原文作键，译文在 Localizable.xcstrings）

    static var accessibilityLabel: String { String(localized: "冥想盆：翻看他记住的东西") }
    static var rememberedTitle: String { String(localized: "他记得的") }
    static func nameLine(_ name: String) -> String { String(localized: "他叫你：\(name)") }
    static var noNameLine: String { String(localized: "他还不知道怎么叫你。") }
    static var summaryTitle: String { String(localized: "记得的事") }
    static var noSummaryLine: String { String(localized: "他还没有把什么记成一段话。") }
    static var emptyArchiveLine: String { String(localized: "盆里还没有对话。写点什么，他会记下。") }
    static func drewLine(_ description: String) -> String { String(localized: "（画了：\(description)）") }
    static var unclearLine: String { String(localized: "（他没看清这一句）") }
    static var languageTitle: String { String(localized: "语言") }
    static var languageFollowsSystem: String { String(localized: "跟随系统") }
    /// 两种语言用它们自己的写法，不翻译（选语言的人可能看不懂当前语言）。
    static let languageSimplifiedChinese = "简体中文"
    static let languageEnglish = "English"
    static var languageTakesEffectLater: String { String(localized: "下次打开时生效。") }
    /// 声音开关（决策 100）：和语言同一页、同一种样子。点了当场生效，不印「下次打开时生效」。
    static var soundTitle: String { String(localized: "声音") }
    static var soundOn: String { String(localized: "开着") }
    static var soundOff: String { String(localized: "关着") }
    /// 联系与举报（2026-12-22）：审核准则 1.2 要求生成 AI 内容的 App 有举报渠道，1.5 要求 App 里找得到联系方式。点了打开支持页。
    static var contactEntry: String { String(localized: "联系我们，举报回应") }
    /// 撤回同意（2026-12-22）：隐私政策第 7 节和审核准则 5.1.1(ii) 都要求随时能撤。只在已经同意时出现；点了当场生效，不用二次确认——
    /// 撤错了在纸上再画一个勾就回来，不丢任何东西。
    static var withdrawEntry: String { String(localized: "撤回同意") }
    static var withdrawnNotice: String { String(localized: "已经撤回，之后什么都不再发出去。想重新开始，就在纸上再画一个勾。") }
    static var eraseEntry: String { String(localized: "删除全部日记") }
    static var eraseExplanation: String {
        String(localized: "会删掉：所有日记页、他记得的称呼和事、冥想盆里的全部对话、加密用的钥匙、语言选择、声音开关。删了不能恢复，本子会回到第一次打开的样子。")
    }
    static var eraseHoldWord: String { String(localized: "全部删掉") }
    static var eraseHoldHint: String { String(localized: "按住上面这几个字，墨线画满才删；中途松手就不删。") }
    static var eraseBack: String { String(localized: "不删了") }
    static func eraseFailed(_ items: String) -> String { String(localized: "没能删掉：\(items)。别的已经删了。") }
    static func layoutFailed(_ detail: String) -> String { String(localized: "冥想盆里的东西排不出来（\(detail)）。") }
    static func uncoveredLine(_ characters: String) -> String { String(localized: "有几个字他写不出来：\(characters)") }
    static func archiveProblem(_ detail: String) -> String { String(localized: "冥想盆里的对话历史读不出来（\(detail)）。旧的历史没有被删，也不会被覆盖。") }
}
