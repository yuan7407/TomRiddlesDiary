//
//  CrisisLines.swift
//  模块：Configuration（集中配置，被上层读取，不依赖 UI）
//
//  文件职责：求助条（`CareSlipView`，决策 67）上给真人打的号码，按用户所在地区取；以及求助条的正文模板。
//  2026-12-15 上架就绪新建，取代 `PaperLook.CareSlip.text` 里写死的中国大陆 12356 / 120。
//
//  为什么按地区：首发排除中国大陆，写死的 12356 / 120 对其他地区的用户是打不通的错号。
//  地区取系统「地区」设置（`Locale.current.region`），不是语言：说中文的人可能住在新加坡，说英文的人可能住在香港。
//
//  为什么查不到就给通用说明：编一个号码比不给号码更危险——难受的人照着打，打不通或打错了人。
//  所以表里只放 2026-12-15 逐个打开官方页面、在页面上亲眼看到号码的条目；没核对到的地区一律显示
//  「请找你信任的人说说话；有危险时，请拨打当地的急救电话」，不含任何号码。
//
//  每条号码从哪来：`source` 是求助热线号码的官方页面，`emergencySource` 是急救号码的官方页面（同一页就写同一个），
//  核对日期都是 2026-12-15。号码一旦停用或改号，用户可能在最难的时候打不通，所以发布前、每次大版本前要重新打开这些页面核对。
//
//  服务名用该机构自己的正式名称，逐字照抄、不翻译（用户照着名字去搜也能搜到同一个机构）。
//  唯一例外是 CN：保留改动前的原文案「中国大陆心理援助热线」，求助条中文结果与原来逐字一致。
//
import Foundation
/// 一个地区的求助热线与急救号码。
nonisolated struct CrisisLine: Equatable, Sendable {
    /// 机构 / 热线的正式名称，逐字、不翻译。
    let service: String
    /// 热线号码，按该机构自己页面上的写法（含空格、连字符）。
    let number: String
    /// 当地急救号码。
    let emergency: String
    /// 热线号码的官方来源页面（https）。
    let source: String
    /// 急救号码的官方来源页面（https）。
    let emergencySource: String
}
nonisolated enum CrisisLines {
    /// 按 ISO 3166-1 地区码查。只收录 2026-12-15 在官方页面上核对到号码的地区。
    static let byRegion: [String: CrisisLine] = [
        "US": CrisisLine(service: "988 Suicide & Crisis Lifeline", number: "988", emergency: "911",
                         source: "https://988lifeline.org/",
                         emergencySource: "https://www.nimh.nih.gov/health/find-help"),
        "CA": CrisisLine(service: "9-8-8: Suicide Crisis Helpline", number: "9-8-8", emergency: "9-1-1",
                         source: "https://988.ca/",
                         emergencySource: "https://988.ca/"),
        "GB": CrisisLine(service: "Samaritans", number: "116 123", emergency: "999",
                         source: "https://www.samaritans.org/",
                         emergencySource: "https://www.nhs.uk/nhs-services/urgent-and-emergency-care-services/when-to-call-999/"),
        "AU": CrisisLine(service: "Lifeline", number: "13 11 14", emergency: "000",
                         source: "https://www.lifeline.org.au/",
                         emergencySource: "https://www.lifeline.org.au/"),
        // 厚生労働省「まもろうよ こころ」电话窗口列表的第一条：24 小时、免费。
        "JP": CrisisLine(service: "#いのちSOS", number: "0120-061-338", emergency: "119",
                         source: "https://www.mhlw.go.jp/mamorouyokokoro/",
                         emergencySource: "https://www.fdma.go.jp/"),
        // 该会的「24小時情緒支援熱線」。
        "HK": CrisisLine(service: "香港撒瑪利亞防止自殺會", number: "2389 2222", emergency: "999",
                         source: "https://sbhk.org.hk/",
                         emergencySource: "https://www.gov.hk/en/nonresidents/visitinghk/usefulinfo/emergency.htm"),
        // 卫生福利部的安心專線（2019-07-01 起由 0800-788-995 改为 1925）。
        "TW": CrisisLine(service: "安心專線", number: "1925", emergency: "119",
                         source: "https://www.mohw.gov.tw/cp-16-48244-1.html",
                         emergencySource: "https://www.nfa.gov.tw/"),
        "SG": CrisisLine(service: "Samaritans of Singapore", number: "1767", emergency: "995",
                         source: "https://www.sos.org.sg/",
                         emergencySource: "https://www.sos.org.sg/"),
        // 首发不上大陆区，仍保留（改动前的行为）。服务名沿用原文案，不是机构正式名称（正式名称是「全国统一心理援助热线」）。
        "CN": CrisisLine(service: "中国大陆心理援助热线", number: "12356", emergency: "120",
                         source: "https://english.www.gov.cn/news/202412/26/content_WS676c9202c6d0868f4e8ee46c.html",
                         emergencySource: "https://english.www.gov.cn/news/pressbriefings/202101/08/content_WS5ff7abd0c6d0f725769436ff.html"),
    ]
    /// 求助条正文。有这个地区的号码 → 写出热线与急救号码；没有（或系统没设地区）→ 不含任何号码的通用说明。
    /// - Parameters:
    ///   - region: ISO 3166-1 地区码（生产传 `Locale.current.region?.identifier`）。
    ///   - bundle: 取哪种语言（测试传 en / zh-Hans 的 lproj，生产用主包、跟随系统语言）。
    static func slipText(region: String?, bundle: Bundle = .main) -> String {
        guard let region, let line = byRegion[region] else {
            return String(localized: "这段话不是日记写的。如果你现在很难受，请找你信任的人说说话；有危险时，请拨打当地的急救电话。",
                          bundle: bundle,
                          comment: "求助条正文（这个地区没有核对过的号码时）：印刷体，系统说的；不含任何号码")
        }
        return String(localized: "这段话不是日记写的。如果你现在很难受，可以找真人说话：\(line.service) \(line.number)；有危险时拨 \(line.emergency)。",
                      bundle: bundle,
                      comment: "求助条正文：印刷体，系统说的。三个占位依次是热线名称（不翻译）、热线号码、当地急救号码")
    }
}
