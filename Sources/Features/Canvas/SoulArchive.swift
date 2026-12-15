//
//  SoulArchive.swift
//  模块：Features/Canvas（界面层的状态；依赖 Data）
//
//  文件职责：冥想盆的对话历史在这一次运行里的那一份——读、记、存（计划 Q1，2026-12-15，决策 98）。
//  规矩照 `SoulMemory`：启动时从加密文件读出；每记一轮就存回去；读不出来时如实报（`problem`），
//  并且**不再往那个文件里写**，免得拿空历史把原来的覆盖掉。
//
//  ── 为什么和 `SoulMemory` 分开，不往 `DiaryMemory` 里加一个字段 ──
//  · 失败域独立：历史文件坏了，他照样记得你叫什么、记得的事照样发给模型；反过来也一样。
//  · 用途不同：记忆每一轮都发给模型；历史**从不发给模型**，只给冥想盆看。分开以后「历史不外发」由类型保证，
//    `OracleRequest` 里根本没有能放它的地方。
//  · 和压缩的关系：`DiaryMemory.folded` 只从记忆的「最近几轮」里拿掉已压的轮次；历史一条不删。
//  · 并行分支可能也在改 `DiaryMemory`（身份已揭露），分开存不和它撞格式。
//
//  `retire()`：「删除全部日记」时先让旧的这份停笔（之后不再写盘），再删文件——
//  不然删完以后，还在路上的那一轮会把旧对话写回来。
//
import Foundation

@MainActor
@Observable
final class SoulArchive {
    /// 全部对话。
    private(set) var archive: ConversationArchive
    /// 出了什么问题。nil = 好好的。冥想盆把它印出来。
    private(set) var problem: MemoryVaultError?

    /// nil = 只在内存里（测试用），不读不写文件。
    private let vault: MemoryVault?
    /// 读坏了以后不再写；retire 以后也不再写。
    private var writingBlocked = false

    init(vault: MemoryVault?) {
        self.vault = vault
        guard let vault else {
            archive = ConversationArchive()
            return
        }
        do {
            archive = try vault.loadValue(ConversationArchive.self) ?? ConversationArchive()
        } catch {
            archive = ConversationArchive()
            problem = error as? MemoryVaultError ?? .unreadable(String(describing: type(of: error)))
            writingBlocked = true
        }
    }

    /// 生产用：`soul-archive.sealed` + 钥匙串里和记忆同一把钥匙。拿不到目录时如实报，这次运行只记在内存里。
    static func onDevice() -> SoulArchive {
        do {
            return SoulArchive(vault: try MemoryVault.onDevice(fileName: InteractionSettings.Memory.archiveFileName))
        } catch {
            let archive = SoulArchive(vault: nil)
            archive.problem = .unwritable("找不到存放对话历史的目录：\(type(of: error))")
            return archive
        }
    }

    /// 记下一轮并存盘。
    func record(_ turn: ArchivedTurn) {
        archive.append(turn)
        guard let vault, !writingBlocked else { return }
        do {
            try vault.saveValue(archive)
        } catch {
            problem = error as? MemoryVaultError ?? .unwritable(String(describing: type(of: error)))
        }
    }

    /// 不再写盘（「删除全部日记」用，见文件头）。
    func retire() {
        writingBlocked = true
    }

    /// 冥想盆里印的那句话：说的是对话历史，不是他的记忆。不含任何日记内容。
    var problemSentence: String? {
        guard let problem else { return nil }
        return switch problem {
        case .keyMissing: PensieveLook.archiveProblem("钥匙串里找不到钥匙")
        case .keychain(let status): PensieveLook.archiveProblem("钥匙串出错 \(status)")
        case .unreadable(let detail): PensieveLook.archiveProblem(detail)
        case .unwritable(let detail): String(localized: "这一轮没能记进冥想盆（\(detail)）。")
        }
    }
}
