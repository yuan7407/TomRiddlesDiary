//
//  SoundPreference.swift
//  模块：Data（端侧存储；只用 Foundation）
//
//  文件职责：记住「声音开着还是关着」。只存一个布尔值，存在 UserDefaults。
//
//  为什么放 UserDefaults、不进加密的 MemoryVault：
//  这是一个界面偏好，不是日记内容，也不是他的记忆；泄露它不说明任何关于你的事。
//  加密存储是给日记和记忆的，偏好放进去只会让「删除全部数据」和读写路径都更复杂。
//
//  开关的界面还没有（2026-11，决策 100）：冥想盆分支合入以前，这条分支上没有设置页，
//  而写字那张纸上不放控件（决策 20）。手机的静音键照样能让声音全部静音（会话类别是 `.ambient`）。
//  合入冥想盆时要做两件事：开关接 `DiarySound.setEnabled(_:)`；`key` 加进 `DiaryEraser.onDevice()` 的清单。
//

import Foundation

/// 声音开关的持久化。读写都走传进来的 `UserDefaults`，测试用独立的 suite。
nonisolated enum SoundPreference {
    /// UserDefaults 里的键。
    static let key = "sound.enabled"

    /// 读出开关。从没存过时返回 `default`（取值见 `SoundFeel.enabledByDefault`）。
    static func load(from defaults: UserDefaults, default fallback: Bool) -> Bool {
        guard defaults.object(forKey: key) != nil else { return fallback }
        return defaults.bool(forKey: key)
    }

    /// 存下开关。
    static func save(_ on: Bool, to defaults: UserDefaults) {
        defaults.set(on, forKey: key)
    }
}
