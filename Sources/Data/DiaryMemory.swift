//
//  DiaryMemory.swift
//  模块：Data（只依赖 Foundation）
//
//  文件职责：他记得的东西是什么、怎么增长、什么时候该压缩（计划 K 组，决策 84、86）。纯数据，可测。
//
//  记五样：
//  · 称呼：你告诉他怎么叫你（模型回答里的「称呼：…」那一行）。
//  · 他记得的事：更早的对话被模型压成的一小段话（K4）。
//  · 最近几轮：还没被压进去的对话，原样留着（你写的那句 + 他回的那句）。
//  · 他报过名字没有（2026-11-19 用户：揭露后提示里的「？」换成「汤姆·里德尔」，一直保持，重开也是）。
//    只会从「没报」变成「报了」，没有变回去的路：用户要的是「一直保持」。
//    旧的记忆文件里没有这一项：按「没报」读，不报错，其余三样原样读出（见 `init(from:)`）。
//  · 你问过他一次他是谁没有（同日用户「多一轮神秘感」：第一次被问不报名字，第二次才报）。
//    每一轮都是新请求，他自己不知道被问过几次，只能记在这里、随请求告诉他。也是单向的，旧文件里没有按「没问过」读。
//  · 当前主要语言（2026-12-16 用户定）：你最近一次**写字**用的语言（基础语言代码，如 zh、en、ja）。
//    画的那一轮、看不清的那一轮他就用它回；没记过就用默认回复语言（系统语言，或冥想盆里手选的界面语言）。
//    加的是可选字段：老的记忆文件里没有它，照样读得出来（读出来是 nil）。
//
//  为什么要压而不是一直攒：每一轮都要把记得的东西发给模型，攒得越多请求越慢越贵，
//  而且模型面对一长串旧对话反而抓不住重点。压的规则见 `InteractionSettings.Memory`。
//
//  2026-12-15 又加一样：同意把日记交给模型服务读的记录（`sharingConsent`，上架就绪，审核准则 5.1.2(i)）。
//  放在这里是因为用户要求同意状态存进现有加密存储；Optional，旧文件没有这个键时读出来是 nil（还没同意）。
//  改它的两个方法放在文件末尾的扩展里：字段是 `private(set)`，只有同一个文件里的扩展能改。
//

import Foundation

nonisolated struct DiaryMemory: Codable, Equatable, Sendable {
    /// 你让他怎么叫你。nil = 还不知道。
    private(set) var name: String?
    /// 他记得的事（更早几轮被压成的一段话）。nil = 还没压过。
    private(set) var summary: String?
    /// 还没被压进去的对话，旧的在前。
    private(set) var turns: [OracleTurn] = []
    /// 他在某一句回应里说出过自己是谁（模型回答里的「说出名字：是」）。
    private(set) var identityRevealed = false
    /// 你问过他一次他是谁（模型回答里的「问你是谁：是」），他那次没报名字。
    private(set) var identityAsked = false
    /// 用户同意把日记交给模型服务读的记录（见 `SharingConsent`）。nil = 还没同意或已撤回：一个请求都不发。
    /// 旧文件缺这个键时解码成 nil（见 `init(from:)`）。
    private(set) var sharingConsent: SharingConsent?
    /// 当前主要语言（基础语言代码）。nil = 还没从你写的字里看出过。
    private(set) var language: String?

    /// 记下一轮对话。模型这一轮如果读出了称呼，也一起记下（太长的不收，见 `nameMaxCharacters`）；
    /// 这一轮写的字看得出语言，就换成它（画、看不清的那一轮传 nil，不动原来的）。
    mutating func record(_ turn: OracleTurn, name newName: String?, language newLanguage: String? = nil) {
        turns.append(turn)
        if let newLanguage { language = newLanguage }
        if let newName = newName?.trimmingCharacters(in: .whitespacesAndNewlines), !newName.isEmpty,
           newName.count <= InteractionSettings.Memory.nameMaxCharacters {
            name = newName
        }
    }

    /// 他这一句报了名字。单向：之后一直算报过（见文件头）。
    mutating func noteIdentityRevealed() {
        identityRevealed = true
    }

    /// 你问了他是谁，他这一句没报名字。单向：下一次再问就是「第二次」。
    mutating func noteIdentityAsked() {
        identityAsked = true
    }

    /// 该压了吗：原样的轮数攒到「保留轮数 + 一批」时，返回最旧的那一批；否则 nil。
    var turnsToFold: [OracleTurn]? {
        let m = InteractionSettings.Memory.self
        guard turns.count >= m.verbatimTurns + m.foldBatch else { return nil }
        return Array(turns.prefix(m.foldBatch))
    }

    /// 压好了：最旧的 `count` 轮已经写进新的「他记得的事」，从原样那堆里拿掉。
    /// - Precondition: 这 `count` 轮必须正是 `turnsToFold` 当时给出的那几轮（调用方保证压的过程中没人删轮）。
    mutating func folded(_ count: Int, into newSummary: String) {
        precondition(count <= turns.count, "压掉的轮数比现有的还多：\(count) > \(turns.count)")
        turns.removeFirst(count)
        summary = newSummary
    }
}
nonisolated extension DiaryMemory {
    private enum CodingKeys: String, CodingKey {
        case name, summary, turns, identityRevealed, identityAsked, sharingConsent, language
    }
    /// 自己写解码只为一件事：`identityRevealed`、`identityAsked`、`sharingConsent` 是后加的，K3 起存下的旧文件里没有这些键。
    /// 编译器合成的解码遇到缺键会抛错，那会让「读不出来」挡住用户原有的称呼和对话
    /// （`SoulMemory` 读坏了就不再写，等于这份记忆从此停住）。缺这个键 = 还没报过名字 / 还没同意，这是真实的旧状态，不是兜底。
    /// 其余键照合成版的规矩：`turns` 必须在，`name`/`summary`/`language` 可缺（`language` 是 2026-12-16 加的可选项）。编码仍由编译器按 `CodingKeys` 合成。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        turns = try container.decode([OracleTurn].self, forKey: .turns)
        identityRevealed = try container.decodeIfPresent(Bool.self, forKey: .identityRevealed) ?? false
        identityAsked = try container.decodeIfPresent(Bool.self, forKey: .identityAsked) ?? false
        sharingConsent = try container.decodeIfPresent(SharingConsent.self, forKey: .sharingConsent)
        language = try container.decodeIfPresent(String.self, forKey: .language)
    }
}

// MARK: 同意把日记交给模型服务读（上架就绪，审核准则 5.1.2(i)）
nonisolated extension DiaryMemory {
    /// 用户在纸上画了勾：记下同意的时刻和同意的是哪一版同意书。
    mutating func grantSharingConsent(at date: Date, noticeVersion: Int = ConsentSettings.noticeVersion) {
        sharingConsent = SharingConsent(agreedAt: date, noticeVersion: noticeVersion)
    }

    /// 撤回同意：从下一轮起一个请求都不发，下次翻开本子重新问。
    mutating func revokeSharingConsent() {
        sharingConsent = nil
    }
}
