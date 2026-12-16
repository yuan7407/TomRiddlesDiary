//
//  SoundBank.swift
//  模块：Features/Audio（播放层；依赖 AVFoundation。只有这个目录碰 AVFoundation）
//
//  文件职责：启动时把要用的声音一次合成好（`SoundBankSamples`，纯数据），
//  再把采样数组包成 AVAudioEngine 能播的缓冲区（`SoundBank.buffer(from:)`）。
//
//  为什么在运行时合成、不放音频文件（决策 100）：素材全是本项目的代码算出来的，授权没有疑问，
//  包体积不增加；调音色只改 `SoundFeel` 里的数。来源与授权登记在 README「声音素材来源与授权」。
//
//  为什么分两步渲染：Debug 构建里 32 秒的背景乐要算好几秒（FEAT-001 实测，8000 Hz 约 1.2 秒，
//  44 100 Hz 约 6–7 秒）。音效和笔声很短，先算好就能先响；背景乐本来就是慢慢淡入的，晚几秒没人察觉。
//  两步都在 `Task.detached` 里跑，不占主线程。
//

import AVFoundation
import Foundation

/// 合成好的一次性音效和写字声循环素材（单声道，`SoundFeel.sampleRate`）。纯数据，可跨线程传。
nonisolated struct SoundBankSamples: Sendable {
    /// 每个音效一段。
    var cues: [SoundCue: [Float]]

    /// 你写字时循环播放的擦纸声，`SoundFeel.penScratch.textureVariants` 份，每一笔随机挑一份。
    var penTextures: [[Float]]

    /// 合成全部音效和写字声素材。种子不同，每次启动的噪声细节就不同。
    static func render(seed: UInt64) -> SoundBankSamples {
        var generator = SeededRandomNumberGenerator(seed: seed)
        var cues: [SoundCue: [Float]] = [:]
        for cue in SoundCue.allCases {
            cues[cue] = SoundFeel.recipe(for: cue).render(sampleRate: SoundFeel.sampleRate, seed: generator.next())
        }
        let textureSeed = generator.next()
        let penTextures = (0 ..< max(0, SoundFeel.penScratch.textureVariants)).map { variant in
            PenScratch.texture(
                variant: variant,
                configuration: SoundFeel.penScratch,
                sampleRate: SoundFeel.sampleRate,
                seed: textureSeed
            )
        }
        return SoundBankSamples(cues: cues, penTextures: penTextures)
    }

    /// 合成背景乐的一个循环（长度正好 `SoundFeel.ambient.loopSeconds`，首尾无缝）。单独一步，见文件头。
    static func renderAmbient(seed: UInt64) -> [Float] {
        SoundFeel.ambient.render(sampleRate: SoundFeel.sampleRate, seed: seed)
    }
}

/// 把采样数组变成 AVAudioEngine 的缓冲区。
@MainActor
enum SoundBank {
    /// 所有声音共用的格式：单声道 Float32，`SoundFeel.sampleRate`。混音器负责转成硬件的声道数和采样率。
    static let format = AVAudioFormat(standardFormatWithSampleRate: SoundFeel.sampleRate, channels: 1)

    /// 单声道缓冲区；空数组或格式建不出来时返回 nil（调用方就不播这一声）。
    static func buffer(from samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty, let format,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0]
        else { return nil }
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel.update(from: base, count: samples.count)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}
