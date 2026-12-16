//
//  PenScratch.swift
//  模块：Sound（纯逻辑，只依赖 Foundation；可以用 StrokeEngine 的值类型，不碰 Configuration）
//
//  文件职责：写字的声音。三件东西：
//  · `PenScratch.texture`：一小段可无缝循环的笔尖擦纸声，给你自己写字时用（播放层按笔速调它的音量）；
//  · `PenScratch.track`：他回应时的整条笔声，直接从回应的 `StrokeSequence` 算出来
//    （可以分段算：`segmentEnds` 只在两笔之间切，`remainder` 把晚到的一段对齐到他现在写到的地方）；
//  · `PenScratchFollower`：把你笔尖的移动换成「此刻这层擦纸声该多响」。
//
//  为什么他的笔声要整条按笔画算，而不是放一段循环再开关：
//  `HapticScore` 已经证明了这条路：时刻由同一份笔画时间轴决定，声音、触感、画面三者不可能错位。
//  这里用和 `HapticScore.beats` / `StrokeReplayTimeline` 完全相同的时钟累加
//  （墨从 clock + pauseBefore 开始，clock += totalDuration），从半中间开始时，已经写完的笔不出声、时间从 0 重新算。
//  一笔之内的响度跟着笔速走：笔速取 `StrokeEasing.progress` 的差分（最小急动度曲线，两端为零），
//  所以起笔从无声渐响、收笔渐弱，和画面上的加减速是同一条曲线，不需要任何新常数。
//  轻重跟着压感：和触感一样取这一笔的平均压感映射到 `pressureGainDb`，画面上的粗细、手里的轻重、耳朵里的响度是同一个数。
//  笔间停顿完全无声。
//
//  为什么你写字用「循环 + 跟随音量」：你的笔画是现场写的，没有事先知道的时间轴；
//  PencilKit 只告诉播放层笔尖在哪，`PenScratchFollower` 把它换成音量（D1 单位：字高 / 秒）。
//
//  具体数值全部在 `SoundFeel.penScratch` / `SoundFeel.penFollower`，**全部没有真机验证**。
//
import Foundation

nonisolated struct PenScratchConfiguration: Equatable, Sendable {
    /// 你写字时用的循环素材多长（秒）、准备几份不同的（每一笔随机挑一份，避免听出重复）。
    var textureSeconds: Double
    var textureVariants: Int
    /// 擦纸声的带通中心（Hz）与 Q。
    var bandHz: Double
    var q: Double
    /// 再切掉多低的频率（Hz）：笔尖擦纸没有低音，低频只会让它变成「风声」。
    var highpassHz: Double
    /// 纸纤维颗粒：响度每秒随机起伏多少次、起伏多深（0…1）。
    var grainRate: Double
    var grainDepth: Double
    /// 最轻到最重的压感对应的增益（dB，相对 `peakDb`）。
    var pressureGainDb: ClosedRange<Double>
    /// 每一笔随机的音高偏移（±音分）与增益偏移（±dB）。
    var pitchJitterCents: Double
    var gainJitterDb: Double
    /// 落笔那一下「嗒」：相对 `peakDb` 的增益（dB）与时长（秒）。
    var tapGainDb: Double
    var tapSeconds: Double
    /// 每段擦纸声两端的淡入淡出（秒），也是循环素材首尾交叉的长度。只为消掉咔哒。
    var edgeFadeSeconds: Double
    /// 最重的一笔、没有随机偏移时的峰值（dBFS）。随机偏移会让个别笔画高出最多 `gainJitterDb`。
    var peakDb: Double
}

nonisolated enum PenScratch {
    /// 一段可无缝循环的擦纸声（第 `variant` 份）。长度正好 `textureSeconds × sampleRate`（向上取整）。
    /// 同一个种子、同一个 variant 永远得到同样的结果；不同 variant 是不同的噪声。
    static func texture(
        variant: Int,
        configuration: PenScratchConfiguration,
        sampleRate: Double,
        seed: UInt64
    ) -> [Float] {
        let count = SoundSynthesis.sampleCount(seconds: configuration.textureSeconds, sampleRate: sampleRate)
        guard count > 0 else { return [] }
        var generator = SeededRandomNumberGenerator(seed: variantSeed(seed, variant))
        let overlap = min(count, SoundSynthesis.sampleCount(seconds: configuration.edgeFadeSeconds, sampleRate: sampleRate))
        let raw = scratchNoise(
            count: count + overlap,
            centreHz: configuration.bandHz,
            configuration: configuration,
            sampleRate: sampleRate,
            using: &generator
        )
        return SoundSynthesis.normalize(
            SoundSynthesis.foldedLoop(raw, loopCount: count),
            peak: SoundSynthesis.gain(fromDecibels: configuration.peakDb)
        )
    }

    /// 他这段回应的整条笔声。
    ///
    /// - Parameters:
    ///   - startingAt: 从第几秒开始要（回应写到一半时才开始出声，比如刚从后台回来）。
    ///     这之前已经写完的笔不出现；正在写的那一笔只保留剩下的部分，时间从 0 重新算。
    ///   - until: 要到第几秒为止（分段渲染用，见 `segmentEnds`）。默认到结尾。
    ///     这之后才落下的笔不出现；只该在两笔之间截断——截在一笔中间，那一笔的尾巴会被当成收笔淡掉。
    /// - Returns: 长度 ⌈(min(totalDuration, until) − offset) × sampleRate⌉ 的单声道采样；offset 已过终点时为空。
    ///
    /// 每一笔的随机偏移（音高、增益、噪声）只由种子和它是第几笔决定，与 `offset`、`until` 无关：
    /// 从半中间接上、或者分段渲染再接起来，后面的笔听起来和从头整条播放时一样。
    static func track(
        for sequence: StrokeSequence,
        startingAt offset: TimeInterval = 0,
        until limit: TimeInterval = .infinity,
        configuration: PenScratchConfiguration,
        sampleRate: Double,
        seed: UInt64
    ) -> [Float] {
        let offset = max(0, offset)
        let count = SoundSynthesis.sampleCount(seconds: min(sequence.totalDuration, limit) - offset, sampleRate: sampleRate)
        guard count > 0 else { return [] }
        var output = [Float](repeating: 0, count: count)
        var master = SeededRandomNumberGenerator(seed: seed)
        let fadeCount = SoundSynthesis.sampleCount(seconds: configuration.edgeFadeSeconds, sampleRate: sampleRate)
        let tapCount = SoundSynthesis.sampleCount(seconds: configuration.tapSeconds, sampleRate: sampleRate)
        // 第一个采样（时刻 offset 之后）落在哪个下标。向上取整：采样时刻不早于这个时刻。
        func index(at time: TimeInterval) -> Int {
            Int(((time - offset) * sampleRate).rounded(.up))
        }

        // 和 `HapticScore.beats`、`StrokeReplayTimeline` 用同一种累加方式，三者的时刻才对得上。
        var clock: TimeInterval = 0
        for stroke in sequence.strokes {
            let start = clock + stroke.pauseBefore
            let end = start + stroke.duration
            clock += stroke.totalDuration
            // 每一笔都抽同样多次随机数，不管它出不出声：随机偏移与 offset 无关。
            var generator = SeededRandomNumberGenerator(seed: master.next())
            // unitInterval·2 − 1 把 0…1 换成 −1…1。
            let pitchCents = (master.unitInterval() * 2 - 1) * configuration.pitchJitterCents
            let jitterDb = (master.unitInterval() * 2 - 1) * configuration.gainJitterDb
            guard end > offset, !stroke.samples.isEmpty else { continue }

            let pressure = stroke.samples.reduce(0) { $0 + $1.pressure } / Double(stroke.samples.count)
            let weight = min(1, max(0, pressure))
            let range = configuration.pressureGainDb
            let pressureDb = range.lowerBound + (range.upperBound - range.lowerBound) * weight

            if start >= offset, start < limit, tapCount > 0 {
                let first = index(at: start)
                let tap = SoundSynthesis.whiteNoise(count: tapCount, using: &generator)
                let gain = SoundSynthesis.gain(fromDecibels: configuration.peakDb + pressureDb + configuration.tapGainDb)
                var shaped = [Float](repeating: 0, count: tapCount)
                for sample in 0..<tapCount {
                    // 落笔是瞬间的：起点满幅，线性收到 0。
                    let envelope = SoundSynthesis.attackHoldRelease(
                        at: Double(sample) / sampleRate,
                        duration: configuration.tapSeconds,
                        attack: 0,
                        release: configuration.tapSeconds
                    )
                    shaped[sample] = Float(Double(tap[sample]) * envelope * gain)
                }
                SoundSynthesis.mix(shaped, into: &output, at: first)
            }

            guard stroke.duration > 0 else { continue }
            let first = max(0, index(at: start))
            let last = min(count, index(at: end))
            guard last > first else { continue }
            let length = last - first
            let noise = scratchNoise(
                count: length,
                centreHz: configuration.bandHz * SoundSynthesis.rate(fromCents: pitchCents),
                configuration: configuration,
                sampleRate: sampleRate,
                using: &generator
            )
            let gain = SoundSynthesis.gain(fromDecibels: configuration.peakDb + pressureDb + jitterDb)
            // 一个采样占这一笔的几分之几；笔速 = 这一步里笔走过的长度比例。
            let step = 1 / (stroke.duration * sampleRate)
            // 最小急动度曲线在中点最快，用中点那一步归一，笔速落在 0…1。
            let fastest = StrokeEasing.progress(0.5 + step / 2) - StrokeEasing.progress(0.5 - step / 2)
            for sample in 0..<length {
                let time = offset + Double(first + sample) / sampleRate
                let fraction = (time - start) / stroke.duration
                let speed = fastest > 0
                    ? (StrokeEasing.progress(fraction + step) - StrokeEasing.progress(fraction)) / fastest
                    : 1
                let edge = fadeCount > 0
                    ? min(1, Double(sample) / Double(fadeCount), Double(length - 1 - sample) / Double(fadeCount))
                    : 1
                output[first + sample] += Float(Double(noise[sample]) * gain * min(1, max(0, speed)) * edge)
            }
        }
        return output
    }

    /// 把「从 `offset` 秒到结尾」切成几段渲染时，每段的终点（秒；最后一个就是结尾）。
    ///
    /// 为什么分段：整条回应一次算完才能开播，算的那段时间里他已经写了几笔，那几笔就哑了。
    /// 分段后第一段很快算好，后面的段在前一段播着的时候算。
    /// 段只在一笔写完的时刻切（和 `track` 同一种时钟累加），所以没有哪一笔被切成两半，接缝落在笔间停顿里、听不出来。
    /// 每段至少 `minimumSeconds`；一笔本身比它长时，这一段就到那一笔写完为止。
    static func segmentEnds(
        for sequence: StrokeSequence,
        from offset: TimeInterval,
        minimumSeconds: TimeInterval
    ) -> [TimeInterval] {
        let total = sequence.totalDuration
        let offset = max(0, offset)
        guard offset < total else { return [] }
        var ends: [TimeInterval] = []
        var segmentStart = offset
        var clock: TimeInterval = 0
        for stroke in sequence.strokes {
            clock += stroke.totalDuration
            guard clock > offset, clock < total, clock - segmentStart >= minimumSeconds else { continue }
            ends.append(clock)
            segmentStart = clock
        }
        ends.append(total)
        return ends
    }
    /// 一段从 `renderedFrom` 秒开始渲染好的笔声，在第 `elapsed` 秒才排上播放时该播的部分。
    ///
    /// 还没到这段的起点（`elapsed ≤ renderedFrom`）就整段原样返回：排在前一段后面，无缝接上。
    /// 已经过了起点，就丢掉已经过去的那几帧（向上取整，播出来的声音不早于画面），
    /// 并在首尾各淡 `edgeFadeSeconds`——从一笔的半中间接上时开头不咔哒。整段都过去了返回空。
    static func remainder(
        of samples: [Float],
        renderedFrom start: TimeInterval,
        at elapsed: TimeInterval,
        sampleRate: Double,
        edgeFadeSeconds: Double
    ) -> [Float] {
        let skip = Int(((elapsed - start) * sampleRate).rounded(.up))
        guard skip > 0 else { return samples }
        guard skip < samples.count else { return [] }
        var rest = Array(samples[skip...])
        SoundSynthesis.fadeEdges(&rest, fadeCount: SoundSynthesis.sampleCount(seconds: edgeFadeSeconds, sampleRate: sampleRate))
        return rest
    }
    /// 擦纸声的原料：白噪声 → 带通 → 高通 → 纸纤维颗粒，峰值归一到 1。
    private static func scratchNoise(
        count: Int,
        centreHz: Double,
        configuration: PenScratchConfiguration,
        sampleRate: Double,
        using generator: inout SeededRandomNumberGenerator
    ) -> [Float] {
        let raw = SoundSynthesis.whiteNoise(count: count, using: &generator)
        var band = Biquad(kind: .bandpass, frequency: centreHz, q: configuration.q, sampleRate: sampleRate)
        var highpass = Biquad(kind: .highpass, frequency: configuration.highpassHz, q: Biquad.butterworthQ, sampleRate: sampleRate)
        var grain = ValueNoise(seed: generator.next())
        var output = [Float](repeating: 0, count: raw.count)
        for index in raw.indices {
            let filtered = highpass.process(band.process(Double(raw[index])))
            let fibre = 1 - configuration.grainDepth * grain.next(rate: configuration.grainRate, sampleRate: sampleRate)
            output[index] = Float(filtered * fibre)
        }
        return SoundSynthesis.normalize(output, peak: 1)
    }

    /// 由总种子派生第 `variant` 份素材的种子：同一个总种子下各份互不相同。
    private static func variantSeed(_ seed: UInt64, _ variant: Int) -> UInt64 {
        var generator = SeededRandomNumberGenerator(seed: seed)
        var derived = generator.next()
        for _ in 0..<max(0, variant) {
            derived = generator.next()
        }
        return derived
    }
}

/// 你的笔尖此刻在做什么。点是页面坐标（点），时刻用 `ContinuousClock`。
nonisolated enum PenMotion: Equatable, Sendable {
    case began(Point2D, ContinuousClock.Instant)
    case moved(Point2D, ContinuousClock.Instant)
    case ended
}

nonisolated struct PenScratchFollowerConfiguration: Equatable, Sendable {
    /// 笔速低于这个值（字高 / 秒）完全无声：笔尖停在纸上、只是手微微动时不该沙沙响。
    var silentBelow: Double
    /// 笔速达到这个值（字高 / 秒）时满音量。
    var fullAt: Double
    /// 音量变大、变小时的平滑时间常数（秒）。变大要快（落笔就有声），变小稍慢（不会一顿一顿地断）。
    var attackSeconds: Double
    var releaseSeconds: Double
    /// 一个字高是多少页面点，用来把点 / 秒换成字高 / 秒（单位约定 D1）。
    var pointsPerGlyphHeight: Double
}

/// 把笔尖的移动换成擦纸声的音量（0…1）。
///
/// 笔速线性映射：`silentBelow` 及以下为 0，`fullAt` 及以上为 1；
/// 再做一阶平滑（每次按 1 − e^(−dt/τ) 靠近目标，τ 在变大时取 attack、变小时取 release），
/// 这样一次异常大的位移不会让音量跳一下。`.ended` 立刻归 0 并忘掉上一个点。
nonisolated struct PenScratchFollower: Sendable {
    let configuration: PenScratchFollowerConfiguration
    private(set) var currentGain: Double = 0
    private var last: (point: Point2D, time: ContinuousClock.Instant)?

    init(configuration: PenScratchFollowerConfiguration) {
        self.configuration = configuration
    }

    mutating func gain(after motion: PenMotion) -> Double {
        switch motion {
        case .ended:
            currentGain = 0
            last = nil
        case .began(let point, let time):
            currentGain = 0
            last = (point, time)
        case .moved(let point, let time):
            // 没收到 began 就收到 moved（手势识别偶尔如此）：当作从这里落笔。
            guard let previous = last else {
                last = (point, time)
                return currentGain
            }
            let elapsed = (time - previous.time).inSeconds
            guard elapsed > 0 else { return currentGain }
            last = (point, time)
            let glyphHeights = point.distance(to: previous.point) / max(configuration.pointsPerGlyphHeight, Double.ulpOfOne)
            let target = Self.target(speed: glyphHeights / elapsed, configuration: configuration)
            let timeConstant = target > currentGain ? configuration.attackSeconds : configuration.releaseSeconds
            let blend = 1 - exp(-elapsed / max(timeConstant, Double.ulpOfOne))
            currentGain += (target - currentGain) * blend
        }
        return currentGain
    }

    /// 笔速（字高 / 秒）对应的目标音量。
    private static func target(speed: Double, configuration: PenScratchFollowerConfiguration) -> Double {
        let span = configuration.fullAt - configuration.silentBelow
        guard span > 0 else { return speed >= configuration.fullAt ? 1 : 0 }
        return min(1, max(0, (speed - configuration.silentBelow) / span))
    }
}
