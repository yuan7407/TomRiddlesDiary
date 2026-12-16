//
//  DiaryEraser.swift
//  模块：Data（Foundation + Security）
//
//  文件职责：冥想盆底部的「删除全部日记」（计划 Q4，2026-12-15，兑现 I2/P9 的「删除全部数据」）真正删东西的那一步。
//  输入一份清单（文件 / 文件夹、钥匙串钥匙、UserDefaults 键），逐项删，返回每一项删成没删成。
//
//  ── 不静默兜底 ──
//  任一项删不掉就如实报出来（`ErasureReport.failures`），界面印出哪一项没删；绝不在有失败时说「删干净了」。
//  文件本来就不存在算已删（结果一样：手机上没有它）。钥匙删完再查一次，查得到就算没删掉。
//
//  ── 清单只在 `onDevice()` 一处 ──
//  **以后新增任何落盘状态（新文件、新钥匙、新的 UserDefaults 键），必须加进 `onDevice()` 的清单，**
//  并在 `DiaryEraserTests` 里补一项。现在的清单（2026-12-15 全仓库搜过 UserDefaults / 文件写入）：
//  · Application Support 下的 `soul-memory.sealed`（他记得的东西）与 `soul-archive.sealed`（冥想盆对话历史）；
//  · Documents 下的 `diagnostics/`（DEBUG 存的每轮笔迹图，Release 里不会有，删一个不存在的文件夹算已删）；
//  · 钥匙串里那把加密钥匙；
//  · 语言选择键与本 App 的 `AppleLanguages`；
//  · 声音开关键（`SoundPreference.key`，2026-12-17 冥想盆接上开关时加）。
//  日记页本身不落盘（只在内存里），由界面换掉整个 `DiaryPageModel` 丢掉。
//
import Foundation
import Security

/// 删一项的结果。
nonisolated struct ErasureItem: Equatable, Sendable {
    enum Target: Hashable, Sendable {
        case file(URL)
        case keychainKey
        case defaults(String)
    }

    let target: Target
    /// nil = 删掉了；否则是没删掉的原因（错误类型或状态码，不含日记内容）。
    let failure: String?

    /// 给人看的这一项叫什么（删不掉时印在纸上）。
    var label: String {
        switch target {
        case .file(let url): url.lastPathComponent
        case .keychainKey: String(localized: "钥匙串里的钥匙")
        case .defaults(let key): key
        }
    }
}

nonisolated struct ErasureReport: Equatable, Sendable {
    let items: [ErasureItem]
    var failures: [ErasureItem] { items.filter { $0.failure != nil } }
    var erasedEverything: Bool { failures.isEmpty }
}

nonisolated struct DiaryEraser: Sendable {
    let files: [URL]
    let keys: MemoryKeyStore
    /// `UserDefaults` 不是 Sendable；只在 `erase()` 里同步用一次。
    nonisolated(unsafe) let defaults: UserDefaults
    let defaultsKeys: [String]

    /// 生产用的清单（见文件头：以后新增落盘状态必须加进这里）。
    /// 连 Application Support 目录都拿不到时抛错，由界面如实印出来。
    static func onDevice() throws -> DiaryEraser {
        let support = try MemoryVault.applicationSupportFolder()
        var files = [
            support.appendingPathComponent(InteractionSettings.Memory.fileName),
            support.appendingPathComponent(InteractionSettings.Memory.archiveFileName),
        ]
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            files.append(documents.appendingPathComponent(diagnosticsFolderName, isDirectory: true))
        }
        return DiaryEraser(
            files: files,
            keys: KeychainMemoryKeyStore(),
            defaults: .standard,
            defaultsKeys: [AppLanguage.selectionKey, AppLanguage.appleLanguagesKey, SoundPreference.key]
        )
    }

    /// DEBUG 存每轮笔迹图的文件夹名（`DiaryPageModel.saveDiagnosticImage` 用同一个）。
    static let diagnosticsFolderName = "diagnostics"

    /// 逐项删。一项失败不影响下一项：能删的都删掉，删不掉的如实列出。
    func erase() -> ErasureReport {
        var items: [ErasureItem] = []
        let manager = FileManager.default
        for url in files {
            var failure: String?
            if manager.fileExists(atPath: url.path) {
                do {
                    try manager.removeItem(at: url)
                } catch {
                    failure = String(describing: type(of: error)) + "（\((error as NSError).code)）"
                }
                if failure == nil, manager.fileExists(atPath: url.path) { failure = "删完还在" }
            }
            items.append(ErasureItem(target: .file(url), failure: failure))
        }
        var keyFailure: String?
        do {
            try keys.deleteKey()
            if try keys.loadKey() != nil { keyFailure = "删完还在" }
        } catch let error as MemoryVaultError {
            if case .keychain(let status) = error { keyFailure = "钥匙串 \(status)" } else { keyFailure = "\(error)" }
        } catch {
            keyFailure = String(describing: type(of: error))
        }
        items.append(ErasureItem(target: .keychainKey, failure: keyFailure))
        // UserDefaults 的删除没有失败路径。不回读核对：`AppleLanguages` 读出来会带上系统的全局值，读到不等于没删。
        for key in defaultsKeys {
            defaults.removeObject(forKey: key)
            items.append(ErasureItem(target: .defaults(key), failure: nil))
        }
        return ErasureReport(items: items)
    }
}
