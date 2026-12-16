//
//  SoundRecipe.swift
//  模块：Sound（纯逻辑，只依赖 Foundation）
//
//  文件职责：一次性音效（开本子、合本子、翻页、冥想盆开 / 关、小画浮现）的「配方」和渲染器。
//  一个配方是几层声音按各自的起始时刻叠在一起：
//  · 噪声带（noiseBand）：一段带通噪声，中心频率可以扫、可以打旋，响度带不规则颗粒——纸的沙沙、皮面的吱呀、冥想盆的漩涡；
//  · 闷响（thump）：音高往下掉的正弦加一点低通噪声——书合上、纸落定、水面「噗」的一下；
//  · 铃音（chime）：几个正弦一个接一个响起、各自衰减——冥想盆的银光、小画浮现。
//
//  为什么是「几层 + 参数」而不是每个音效写一个函数：
//  音效的手感要靠反复听、反复改数来调，配方是纯数据，全部写在 `SoundFeel` 里；
//  这里只负责把数据变成采样，换一个音效不需要改这个文件。
//
//  每一层先归一到峰值 1，再乘自己的 `gainDb`，所以层与层之间的 dB 差就是听到的峰值差，
//  不受「带通噪声天然比正弦小多少」这类滤波细节影响。整段最后再归一到配方的 `peakDb`。
//  两端用 `edgeFadeSeconds` 线性淡入淡出，保证第一个和最后一个采样都是 0（不咔哒）。
//  不同的种子得到不同的噪声：同一个音效每次播放都略有不同，像真的纸。
//
import Foundation

/// App 里会用到的一次性音效。
nonisolated enum SoundCue: CaseIterable, Sendable {
    case bookOpen
    case bookClose
    case pageTurn
    case pensieveOpen
    case pensieveClose
    case vignette
}

/// 配方里的一层。时间单位一律是秒，频率是 Hz，增益是 dB（相对于这一层归一后的峰值）。
nonisolated enum SoundLayer: Equatable, Sendable {
    case noiseBand(NoiseBand)
    case thump(Thump)
    case chime(Chime)

    /// 一段带通噪声。中心频率从 `startHz` 按对数（等音程）扫到 `endHz`，
    /// 再叠上以 `swirlHz` 左右摆动 `swirlDepthOctaves` 个八度的打旋；
    /// 响度乘上 1 − `flutterDepth` × 慢变随机值（每秒换 `flutterHz` 次），就是颗粒感。
    nonisolated struct NoiseBand: Equatable, Sendable {
        var offsetSeconds: Double
        var durationSeconds: Double
        var attackSeconds: Double
        var releaseSeconds: Double
        var startHz: Double
        var endHz: Double
        var q: Double
        /// 0 表示没有颗粒感。
        var flutterHz: Double = 0
        var flutterDepth: Double = 0
        /// 0 表示不打旋。
        var swirlHz: Double = 0
        var swirlDepthOctaves: Double = 0
        var gainDb: Double
    }

    /// 一下闷响：正弦从 `startHz` 掉到 `endHz`，音高和响度用同一个时间常数 `decaySeconds` 往下走；
    /// 混进 `noiseMix`（0…1）比例的低通噪声，让它带点「拍在东西上」的质感。响到 −60 dB 为止。
    nonisolated struct Thump: Equatable, Sendable {
        var offsetSeconds: Double
        var startHz: Double
        var endHz: Double
        var decaySeconds: Double
        var noiseLowpassHz: Double
        var noiseMix: Double
        var gainDb: Double
    }

    /// 一串铃音：`partialsHz` 里的音一个接一个响起，相隔 `noteSpacingSeconds`，各自按 `decaySeconds` 衰减。
    nonisolated struct Chime: Equatable, Sendable {
        var offsetSeconds: Double
        var partialsHz: [Double]
        var noteSpacingSeconds: Double
        var decaySeconds: Double
        var gainDb: Double
    }

    var offsetSeconds: Double {
        switch self {
        case .noiseBand(let band): band.offsetSeconds
        case .thump(let thump): thump.offsetSeconds
        case .chime(let chime): chime.offsetSeconds
        }
    }
}

/// 一个一次性音效的完整配方。
nonisolated struct SoundRecipe: Equatable, Sendable {
    var layers: [SoundLayer]
    /// 渲染结果的峰值（dBFS，≤ 0）。播放时的音量另由混音总线决定。
    var peakDb: Double
    /// 首尾淡入淡出的时长（秒），只为消掉端点咔哒，不是音色的一部分。
    var edgeFadeSeconds: Double

    /// 渲染成单声道采样（−1…1）。同一个种子永远得到同样的结果。
    func render(sampleRate: Double, seed: UInt64) -> [Float] {
        var generator = SeededRandomNumberGenerator(seed: seed)
        var placed: [(offset: Int, samples: [Float])] = []
        for layer in layers {
            let offset = Int((max(0, layer.offsetSeconds) * sampleRate).rounded())
            placed.append((offset, layer.render(sampleRate: sampleRate, using: &generator)))
        }
        let count = placed.map { $0.offset + $0.samples.count }.max() ?? 0
        guard count > 0 else { return [] }
        var output = [Float](repeating: 0, count: count)
        for layer in placed {
            SoundSynthesis.mix(layer.samples, into: &output, at: layer.offset)
        }
        SoundSynthesis.fadeEdges(&output, fadeCount: SoundSynthesis.sampleCount(seconds: edgeFadeSeconds, sampleRate: sampleRate))
        return SoundSynthesis.normalize(output, peak: SoundSynthesis.gain(fromDecibels: peakDb))
    }
}

nonisolated extension SoundLayer {
    /// 这一层单独渲染：峰值 = `gainDb`（相对 0 dB），从这一层自己的起点算起。
    func render(sampleRate: Double, using generator: inout SeededRandomNumberGenerator) -> [Float] {
        switch self {
        case .noiseBand(let band): band.render(sampleRate: sampleRate, using: &generator)
        case .thump(let thump): thump.render(sampleRate: sampleRate, using: &generator)
        case .chime(let chime): chime.render(sampleRate: sampleRate)
        }
    }
}

nonisolated extension SoundLayer.NoiseBand {
    func render(sampleRate: Double, using generator: inout SeededRandomNumberGenerator) -> [Float] {
        let count = SoundSynthesis.sampleCount(seconds: durationSeconds, sampleRate: sampleRate)
        guard count > 0 else { return [] }
        var flutter = ValueNoise(seed: generator.next())
        var swirl = SineOscillator(phase: generator.unitInterval())
        let noise = SoundSynthesis.whiteNoise(count: count, using: &generator)
        let startHz = SoundSynthesis.clampedFilterFrequency(startHz, sampleRate: sampleRate)
        let endHz = SoundSynthesis.clampedFilterFrequency(endHz, sampleRate: sampleRate)
        var filter = Biquad(kind: .bandpass, frequency: startHz, q: q, sampleRate: sampleRate)
        var output = [Float](repeating: 0, count: count)
        for index in 0..<count {
            // 走过的比例 0…1：最后一个采样正好是 1，包络在这里落到 0。
            let fraction = count > 1 ? Double(index) / Double(count - 1) : 0
            // 对数扫频：startHz·(endHz/startHz)^fraction，听起来是匀速滑过音程。
            let sweep = startHz * pow(endHz / startHz, fraction)
            let wobble = pow(2, swirlDepthOctaves * swirl.next(frequency: swirlHz, sampleRate: sampleRate))
            filter.retune(frequency: sweep * wobble, q: q, sampleRate: sampleRate)
            let grain = 1 - flutterDepth * flutter.next(rate: flutterHz, sampleRate: sampleRate)
            let envelope = SoundSynthesis.attackHoldRelease(
                at: fraction * durationSeconds,
                duration: durationSeconds,
                attack: attackSeconds,
                release: releaseSeconds
            )
            output[index] = Float(filter.process(Double(noise[index])) * grain * envelope)
        }
        return SoundSynthesis.normalize(output, peak: SoundSynthesis.gain(fromDecibels: gainDb))
    }
}

nonisolated extension SoundLayer.Thump {
    func render(sampleRate: Double, using generator: inout SeededRandomNumberGenerator) -> [Float] {
        let length = SoundSynthesis.ringOutSeconds(decay: decaySeconds)
        let count = SoundSynthesis.sampleCount(seconds: length, sampleRate: sampleRate)
        guard count > 0 else { return [] }
        var lowpass = Biquad(kind: .lowpass, frequency: noiseLowpassHz, q: Biquad.butterworthQ, sampleRate: sampleRate)
        let noise = SoundSynthesis.normalize(
            lowpass.process(SoundSynthesis.whiteNoise(count: count, using: &generator)),
            peak: 1
        )
        let mix = min(1, max(0, noiseMix))
        var tone = SineOscillator()
        var envelope = DecayToSilence(decay: decaySeconds, length: length, sampleRate: sampleRate)
        var output = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let time = Double(index) / sampleRate
            let frequency = endHz + (startHz - endHz) * exp(-time / max(decaySeconds, Double.ulpOfOne))
            let body = (1 - mix) * tone.next(frequency: frequency, sampleRate: sampleRate) + mix * Double(noise[index])
            output[index] = Float(body * envelope.next())
        }
        return SoundSynthesis.normalize(output, peak: SoundSynthesis.gain(fromDecibels: gainDb))
    }
}

nonisolated extension SoundLayer.Chime {
    func render(sampleRate: Double) -> [Float] {
        guard !partialsHz.isEmpty else { return [] }
        let length = SoundSynthesis.ringOutSeconds(decay: decaySeconds)
        let noteCount = SoundSynthesis.sampleCount(seconds: length, sampleRate: sampleRate)
        guard noteCount > 0 else { return [] }
        let spacing = Int((max(0, noteSpacingSeconds) * sampleRate).rounded())
        var output = [Float](repeating: 0, count: spacing * (partialsHz.count - 1) + noteCount)
        for (note, frequency) in partialsHz.enumerated() {
            var tone = SineOscillator()
            var envelope = DecayToSilence(decay: decaySeconds, length: length, sampleRate: sampleRate)
            let start = note * spacing
            for index in 0..<noteCount {
                output[start + index] += Float(tone.next(frequency: frequency, sampleRate: sampleRate) * envelope.next())
            }
        }
        return SoundSynthesis.normalize(output, peak: SoundSynthesis.gain(fromDecibels: gainDb))
    }
}
