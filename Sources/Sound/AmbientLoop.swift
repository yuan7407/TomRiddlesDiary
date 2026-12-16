//
//  AmbientLoop.swift
//  模块：Sound（纯逻辑，只依赖 Foundation）
//
//  文件职责：「隐约的 BGM」——一段首尾无缝的背景循环。由三样东西叠成：
//  · 低音持续音（drone）：几个分音，每个配一个微微走音的孪生振荡器（缓慢的拍频，像空气在动），
//    各自以很慢的周期起伏；
//  · 屋子里的底噪：低通后的噪声，像旧书房里听得见的安静；
//  · 偶尔远远的一声铃：一个循环里几下，时刻和音高由种子决定，尾巴很长。
//
//  为什么要在合成时就保证无缝，而不是播放时淡入淡出接起来：
//  淡入淡出每 32 秒就会有一次音量的呼吸，听久了就是「循环在接头」。这里用三步让接缝本身不存在：
//  1. 每个振荡器和起伏的频率都改成在循环长度里走完整数个周期（`quantizedToWholeCycles`），首尾相位一致；
//  2. 铃声的尾巴超出循环末尾的部分绕回到开头（对循环长度取模）；
//  3. 底噪多渲染一段交叉长度，用等功率交叉折回开头（`foldedLoop`）。
//
//  这里不规定任何具体的音高或音量，数值全部在 `SoundFeel.ambient`。
//
import Foundation

nonisolated struct AmbientLoopRecipe: Equatable, Sendable {
    /// 持续音里的一个分音。
    nonisolated struct Partial: Equatable, Sendable {
        var frequencyHz: Double
        var gainDb: Double
        /// 这个分音完整起伏一次（从无到最响再回到无）要多少秒。
        var swellPeriodSeconds: Double
    }

    /// 远处的铃。
    nonisolated struct Bells: Equatable, Sendable {
        /// 一个循环里响几下。
        var countPerLoop: Int
        /// 每一下从这几个音高里随机挑一个（Hz）。
        var pitchesHz: [Double]
        /// 每一下由基音乘上这些比例的分音组成（钟、铃的非谐和分音）。
        var partialRatios: [Double]
        /// 基音衰减的时间常数（秒）。比例为 r 的分音按 decay / r 衰减——高的分音先消失，这是钟声的物理规律。
        var decaySeconds: Double
        var gainDb: Double
    }

    /// 循环多长（秒）。
    var loopSeconds: Double
    var partials: [Partial]
    /// 每个分音的孪生振荡器高多少音分。
    var detuneCents: Double
    var roomNoiseLowpassHz: Double
    var roomNoiseGainDb: Double
    /// 底噪首尾折叠时等功率交叉的长度（秒）。
    var roomNoiseCrossfadeSeconds: Double
    var bells: Bells
    /// 整段循环的峰值（dBFS）。
    var peakDb: Double

    /// 渲染整段循环，长度正好 `loopSeconds × sampleRate`（四舍五入到整数个采样）。
    ///
    /// 各部分的音量是相对的：持续音的每个分音以 `gainDb` 计（相对 0 dB 的满幅正弦），
    /// 底噪和铃也一样，最后整体归一到 `peakDb`。
    func render(sampleRate: Double, seed: UInt64) -> [Float] {
        guard loopSeconds > 0, sampleRate > 0 else { return [] }
        let count = Int((loopSeconds * sampleRate).rounded())
        guard count > 0 else { return [] }
        // 量化用的是真实采样数对应的长度，不是名义上的 loopSeconds，第 count 个采样才正好回到起点相位。
        let loopLength = Double(count) / sampleRate
        var generator = SeededRandomNumberGenerator(seed: seed)
        var output = [Float](repeating: 0, count: count)

        for partial in partials {
            let amplitude = SoundSynthesis.gain(fromDecibels: partial.gainDb)
            let swellHz = partial.swellPeriodSeconds > 0
                ? SoundSynthesis.quantizedToWholeCycles(1 / partial.swellPeriodSeconds, over: loopLength)
                : 0
            let frequencies = [
                partial.frequencyHz,
                partial.frequencyHz * SoundSynthesis.rate(fromCents: detuneCents),
            ].map { SoundSynthesis.quantizedToWholeCycles($0, over: loopLength) }
            var oscillators = frequencies.map { _ in SineOscillator(phase: generator.unitInterval()) }
            // 每个分音的起伏起点随机：否则所有分音会在循环开头同时落到无声，每 32 秒塌陷一次。
            var swell = SineOscillator(phase: generator.unitInterval())
            for index in 0..<count {
                // 0.5 − 0.5·sin：把 −1…1 的正弦换成 0…1 的起伏。
                let level = 0.5 - 0.5 * swell.next(frequency: swellHz, sampleRate: sampleRate)
                var sum = 0.0
                for oscillator in oscillators.indices {
                    sum += oscillators[oscillator].next(frequency: frequencies[oscillator], sampleRate: sampleRate)
                }
                // 两个孪生振荡器取平均，分音的峰值仍是 amplitude。
                output[index] += Float(amplitude * level * sum / Double(oscillators.count))
            }
        }

        let crossfade = min(count, SoundSynthesis.sampleCount(seconds: roomNoiseCrossfadeSeconds, sampleRate: sampleRate))
        var lowpass = Biquad(kind: .lowpass, frequency: roomNoiseLowpassHz, q: Biquad.butterworthQ, sampleRate: sampleRate)
        let room = SoundSynthesis.foldedLoop(
            SoundSynthesis.normalize(
                lowpass.process(SoundSynthesis.whiteNoise(count: count + crossfade, using: &generator)),
                peak: SoundSynthesis.gain(fromDecibels: roomNoiseGainDb)
            ),
            loopCount: count
        )
        SoundSynthesis.mix(room, into: &output, at: 0)

        renderBells(into: &output, loopLength: loopLength, sampleRate: sampleRate, using: &generator)

        return SoundSynthesis.normalize(output, peak: SoundSynthesis.gain(fromDecibels: peakDb))
    }

    private func renderBells(
        into output: inout [Float],
        loopLength: Double,
        sampleRate: Double,
        using generator: inout SeededRandomNumberGenerator
    ) {
        let count = output.count
        guard !bells.pitchesHz.isEmpty, !bells.partialRatios.isEmpty, bells.countPerLoop > 0 else { return }
        let amplitude = SoundSynthesis.gain(fromDecibels: bells.gainDb) / Double(bells.partialRatios.count)
        for _ in 0..<bells.countPerLoop {
            let start = min(count - 1, Int(generator.unitInterval() * Double(count)))
            let pick = min(bells.pitchesHz.count - 1, Int(generator.unitInterval() * Double(bells.pitchesHz.count)))
            let pitch = bells.pitchesHz[pick]
            for ratio in bells.partialRatios where ratio > 0 {
                let decay = bells.decaySeconds / ratio
                // 尾巴最长一个循环：再长就会绕一圈叠在自己身上。
                let length = min(SoundSynthesis.ringOutSeconds(decay: decay), loopLength)
                let samples = min(count, SoundSynthesis.sampleCount(seconds: length, sampleRate: sampleRate))
                var tone = SineOscillator()
                var envelope = DecayToSilence(decay: decay, length: length, sampleRate: sampleRate)
                for index in 0..<samples {
                    let value = amplitude * tone.next(frequency: pitch * ratio, sampleRate: sampleRate) * envelope.next()
                    // 超出循环末尾的尾巴绕回开头：接缝两侧是同一声铃的连续两段。
                    output[(start + index) % count] += Float(value)
                }
            }
        }
    }
}
