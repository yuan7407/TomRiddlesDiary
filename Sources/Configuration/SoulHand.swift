//
//  SoulHand.swift
//  模块：Configuration（集中配置，被装配层读取，不被 StrokeEngine / Handwriting 依赖）
//
//  文件职责：他的字怎么「排」——不排成方阵、字号随话的长短变、写在书脊对面（计划 P3）——
//  这一批常量的唯一定义处。
//
//  数值从哪来：全部照搬网页原型第二版（artifact `17m7Vat37j45NLc8NX7Sab`）的
//  `compose()`、`sizeFor`、`composeHis()`（决策 80）。原型是在 890 × 626 的对开上肉眼调的，
//  **没有真机复核**。长度凡是写「原型单位」的，乘 `PaperLook.pointsPerPrototypeUnit` 换成页面点；
//  写「字高」的是字高的比例，和引擎的单位契约（决策 25）一致。
//
//  2026-11-19：开场那道线按用户要求取消，线的形状常量删掉；提示仍放在原来线下的位置，
//  提示文案改成「在任何地方……跟「？」对话」（理由见 `Opening`）。
//  同日用户补完：他报过名字以后，提示里的「？」换成「汤姆·里德尔」，一直保持（`Opening.hintText(identityRevealed:)`）。
//  2026-12-15 文案改为 String Catalog 本地化（上架就绪）：`Opening.hintText` 跟随系统语言取中 / 英。
//

import Foundation

nonisolated enum SoulHand {
    // MARK: 手排（原型 compose()）

    /// 每一行往右上走：行内每往右一个字高，往上 0.018 字高；每行再各自抖 ±0.007。
    static let lineSlope: Double = -0.018
    static let lineSlopeJitter: Double = 0.014
    /// 第二行起，行首往右错开 0…0.32 字高，左边不齐，像人写的。
    static let lineStartJitter: Double = 0.32
    /// 汉字大小 ±4.5%、其他字 ±2%（原型写的是总幅度 0.09 / 0.04）。
    static let hanSizeJitter: Double = 0.09
    static let otherSizeJitter: Double = 0.04
    /// 字的上下浮动，总幅度 0.05 字高。
    static let verticalJitter: Double = 0.05
    /// 右倾：x 随 y 偏移的比例。汉字 −0.07，拉丁字母 −0.15（手写英文斜得更厉害）。
    static let hanShear: Double = -0.07
    static let latinShear: Double = -0.15
    /// 字缩小时往下沉多少（比例），让小一点的字仍然坐在同一条线上而不是飘在上面。
    static let shrinkSink: Double = 0.62
    /// 汉字的字宽打九七折：方格之间挤一点，不像稿纸。
    static let hanAdvanceFactor: Double = 0.97
    /// 行距：字高的 1.5 倍（原型 lineGap）。
    static let lineSpacingRatio: Double = 1.5

    // MARK: 字号（原型 sizeFor 与五档试排）

    /// 按字数定基准字号（原型单位）：字少写大、字多写小。
    /// `(最多几个字, 字号)`，超过最后一档用 `smallestSize`。
    static let sizeSteps: [(maxCharacters: Int, size: Double)] = [(6, 56), (12, 48), (20, 42), (30, 37), (42, 33)]
    static let smallestSize: Double = 29
    /// 上面这些字号是按原型一栏的行宽（347 原型单位）定的。栏更窄时（外屏一页约 300 点）字号按比例缩小，
    /// 栏更宽时不放大（2026-11-18 真机：外屏上照搬内屏的字号，开场白两句就占了半页，用户「中文怎么写那么大」）。
    static let prototypeLineWidth: Double = 347
    /// 同一句话在这五个比例里各排一次，挑代价最低的：宁可字小一点，也不把一个词拆在两行。
    static let sizeTrials: [Double] = [1, 0.94, 0.88, 0.8, 0.7]
    /// 代价 = 行数 × 3 + 坏断行 × 4 + (1 − 比例) × 12；排出来比可用高度还高再 + 100。
    static let costPerLine: Double = 3
    static let costPerBadBreak: Double = 4
    static let costPerShrink: Double = 12
    static let costIfTooTall: Double = 100
    /// 最后一行少于这么多个字宽，算一次坏断行（只剩一两个字孤零零地挂着）。
    static let orphanWidthInGlyphs: Double = 2.2

    // MARK: 落点（原型 composeHis()）

    /// 隔着书脊写在你对面那页。各边距是原型单位，从纸边或折缝量起。
    /// 左页：离书口 50、离折缝 28；右页：离折缝 16、离书口 62（原型两页用同一个行宽 347，所以不对称）。
    static let leadingPageOuterInset: Double = 50
    static let leadingPageInnerInset: Double = 28
    static let trailingPageInnerInset: Double = 16
    static let trailingPageOuterInset: Double = 62
    /// 起笔的横向位置再随机往里挪 0…10。
    static let startJitter: Double = 10
    /// 上下：最高到离上边 64，最低到离下边 84。
    static let topInset: Double = 64
    static let bottomInset: Double = 84
    /// 和你那句齐平：他的第一行顶边 = 你那句的顶边 − 0.12 字高，再随机 ±7（原型单位）。
    static let alignRaise: Double = 0.12
    static let alignJitter: Double = 14

    // MARK: 开场（计划 P6，原型 startIntro()）

    /// 他先开口。说什么在 Persona.json 的 `opening`（那是他的话）；这里只放「在哪、什么时候、提示放哪」。
    ///
    /// 2026-11-19 用户要求取消开场时他替你在右页划的那道线（原型 withLine）。提示原先挂在线下，
    /// 线去掉以后提示**留在原处**：位置照旧由原型那道线推出（见下面每个值的出处），只是不再画线。
    enum Opening {
        /// 翻开后多久落第一笔（秒）。原型 minAt = 开场 + 1.1：先让纸静一下，再开口。
        static let delay: TimeInterval = 1.1
        /// 他那两行和「你那一页」的哪个高度齐平：纸高的 0.25（原型 present.top = H × 0.25）。
        static let anchorTopOfHeight: Double = 0.25
        /// 对开时提示的中点离折缝右边多远（原型单位）：原型那道线从折缝外 60 起、长 250，中点在 60 + 125。
        static let hintCenterFromFold: Double = 185
        /// 对开时提示的高度：纸高一半（原型那道线的高度）再往下 44 原型单位（原型提示在线中点下方 44）。
        static let hintMidlineOfHeight: Double = 0.5
        static let hintBelowMidline: Double = 44
        /// 提示翻开约 6 秒后淡出来（原型 smooth(5.5, 6.5)）。
        static let hintDelay: TimeInterval = 5.5
        static let hintFade: TimeInterval = 1
        /// 系统说的话，不进人设。跟随系统语言（中 / 英，`Localizable.xcstrings`）：
        /// `PrintedNotice` 用 `Text(String)` 逐字显示，不会替你查翻译，所以在这里取本地化后的字符串。
        /// `bundle` 只给测试用：模拟器默认英文，测试要分别拿中文、英文两版。
        ///
        /// 2026-11-19 用户改：不说「在这一页写」（画布本来就是整张纸，哪里都能写），
        /// 也不说出他是谁——一开始只叫他「？」，他被问到第二次才报名字（见 Persona.json）。
        /// 他报过名字以后（记在加密记忆里，`DiaryMemory.identityRevealed`），「？」换成他的名字，
        /// 之后一直是名字，重开 App 也是（用户原话「换成汤姆里德尔，一直保持包括重开」）。
        /// 分两行：一行放不下对开右页和外屏（约 26 个字、四百来点宽）。
        /// 两种状态各是一整句、各占一个 catalog 键，不拼插值：英文里名字前后的引号和语序跟中文不一样，
        /// 整句翻译才写得自然。中文那句的名字就是 `hiddenName` / `revealedName`（测试守着）。
        static func hintText(identityRevealed: Bool, bundle: Bundle = .main) -> String {
            identityRevealed
                ? String(localized: "在任何地方，用手指或笔，跟「汤姆·里德尔」对话。\n停笔，他会读。", bundle: bundle,
                         comment: "开场提示（他报过名字以后），印在他那两句下面；告诉用户哪里都能写、停笔后他会读")
                : String(localized: "在任何地方，用手指或笔，跟「？」对话。\n停笔，他会读。", bundle: bundle,
                         comment: "开场提示（他还没报名字），印在他那两句下面；「？」是他，名字先不说")
        }
        /// 揭露前提示里怎么叫他（中文那句）。
        static let hiddenName = "？"
        /// 揭露后提示里怎么叫他（中文那句）。带间隔号，和 Persona.json 的 `displayName` 同一个写法（测试守着两处一致）；
        /// 用户原话写的是「汤姆里德尔」，按中文译名惯例加了间隔号。
        /// 换上名字后第一行长 5 个字：用 CoreText 按打包的思源宋体子集、`PaperLook.Printed.openingHint`
        /// 的字号与字距量过，从 294 点变成 363 点。对开时提示中点 x≈693，两边约 512–875：
        /// 右边越过安全区边线（867）约 8 点，仍在屏幕（951）以内；外屏 466 点宽放得下。**没有真机看过。**
        /// 英文那句的宽度没有量过，**没有真机看过**。
        static let revealedName = "汤姆·里德尔"
        /// 外屏只有一页时（计划 S6）：提示在他那两句下面隔多远（原型单位），横向居中。原型没有单页的版式。
        /// 194 = 原来的线隔 150 + 线下 44。隔 150（约 160 点）是给你写称呼留的地方：2026-11-18 真机上用手指写「我叫Tom」
        /// 一行就有一百来点高，原来隔 70 时字压到了线上（用户「留给人写自己称呼的地方又太小了」）。
        static let singlePageHintBelowText: Double = 194
    }
}
