//
//  SoundSynthesis.swift
//  模块：Sound（纯逻辑，只依赖 Foundation；由 scripts/repo_check.sh 守住）
//
//  文件职责：程序化合成用到的全部底层零件——可复现的白噪声、RBJ 双二阶滤波器、
//  起-持-收包络、正好落到零的指数衰减、相位累加的正弦振荡器、慢变随机值、
//  混音 / 归一 / 端点淡入淡出 / 首尾等功率折叠成环，以及分贝、音分换算。
//
//  为什么声音全部在代码里合成，而不是放录音文件（2026-11 用户要求「音效、写字音效、开页翻页合上书、隐约的 BGM」）：
//  · 授权干净：全是本项目自己的代码算出来的，不含第三方录音、采样或音色库，商用发行没有疑问；包体增加 0 字节。
//  · 和仓库规则一致：每个可调的数都在 `Configuration/SoundFeel.swift` 里，重调是改一个数，不是重新导出文件。
//  · 他回应时的笔声可以直接从同一份 `StrokeSequence` 算出来，声音和笔画不可能各走各的（见 `PenScratch`）。
//
//  为什么这一层只许 Foundation：合成是纯计算，要能脱离设备在单测里跑；
//  真正出声的 AVFoundation 只在 `Features/Audio` 出现。这里不读 Configuration——
//  所有参数都由调用方传进来，`sampleRate` 也一律是参数。
//
//  这里出现的数字只有算法本身的常数（2π、RBJ 公式、20·log10、2^(音分/1200)、smoothstep、0.5 中点），
//  旁边都有说明；任何「听起来怎样」的数都不许写在这里。
//
import Foundation

nonisolated enum SoundSynthesis {
    /// 多少秒对应多少个采样（向上取整，保证不短于要求的时长）。非正或非有限的时长得 0。
    static func sampleCount(seconds: Double, sampleRate: Double) -> Int {
        guard seconds.isFinite, sampleRate.isFinite, seconds > 0, sampleRate > 0 else { return 0 }
        return Int((seconds * sampleRate).rounded(.up))
    }

    /// 均匀分布在 −1…1 的白噪声。只用 `SeededRandomNumberGenerator`：同一个种子必得同一段噪声。
    static func whiteNoise(count: Int, using generator: inout SeededRandomNumberGenerator) -> [Float] {
        var samples = [Float](repeating: 0, count: max(0, count))
        for index in samples.indices {
            // 0…1 → −1…1：乘 2 减 1 是区间换算，不是手感参数。
            samples[index] = Float(generator.unitInterval() * 2 - 1)
        }
        return samples
    }

    /// 线性「起-持-收」包络在第 `time` 秒的增益（0…1）。
    ///
    /// 0 秒处为 0（有起音时）、`duration` 处为 0（有收尾时），所以声音两端不会咔哒。
    /// 起音加收尾超过总长时按比例压缩，两段不重叠。区间外一律为 0。
    static func attackHoldRelease(at time: Double, duration: Double, attack: Double, release: Double) -> Double {
        guard time.isFinite, duration > 0, time >= 0, time <= duration else { return 0 }
        let requested = max(0, attack) + max(0, release)
        let scale = requested > duration ? duration / requested : 1
        let attack = max(0, attack) * scale
        let release = max(0, release) * scale
        if attack > 0, time < attack { return time / attack }
        if release > 0, time > duration - release { return max(0, (duration - time) / release) }
        return 1
    }

    /// 指数衰减到多长时间算「响完了」：落到 −60 dB（声学里混响时间 RT60 的通行定义），
    /// 即 e^(−t/τ) = 1/1000，t = τ·ln(1000)。
    static func ringOutSeconds(decay: Double) -> Double {
        max(0, decay) * log(1000)
    }

    /// 把一个频率改成在 `seconds` 秒里正好走完整数个周期：round(f·L)/L。
    ///
    /// 背景乐要首尾无缝循环，靠的就是这一步：每个振荡器在循环末尾都回到起点相位，
    /// 接缝处波形是连续的。改动量最多半个周期 / L（32 秒的循环里不到 0.016 Hz），听不出来。
    /// 结果为 0 表示这个频率在一个循环里连半个周期都不到，此时它退化成常数——仍然无缝。
    static func quantizedToWholeCycles(_ frequency: Double, over seconds: Double) -> Double {
        guard seconds > 0, frequency.isFinite else { return 0 }
        return (frequency * seconds).rounded() / seconds
    }

    /// 分贝 → 线性增益：10^(dB/20)。
    static func gain(fromDecibels decibels: Double) -> Double {
        pow(10, decibels / 20)
    }

    /// 音分 → 播放速率（音高倍数）：2^(音分/1200)，1200 音分是一个八度。
    static func rate(fromCents cents: Double) -> Double {
        pow(2, cents / 1200)
    }

    /// 把 `source` 乘上 `gain` 叠进 `destination`，从第 `offsetSamples` 个采样开始。超出目标的部分丢掉。
    static func mix(_ source: [Float], into destination: inout [Float], at offsetSamples: Int, gain: Float = 1) {
        guard !source.isEmpty else { return }
        let start = max(0, offsetSamples)
        let end = min(destination.count, offsetSamples + source.count)
        guard end > start else { return }
        for index in start..<end {
            destination[index] += source[index - offsetSamples] * gain
        }
    }

    /// 等比缩放到最大绝对值正好等于 `peak`（线性幅度）。全零的输入原样返回，不除以零。
    static func normalize(_ samples: [Float], peak: Double) -> [Float] {
        let current = samples.reduce(Float(0)) { max($0, abs($1)) }
        guard current > 0, current.isFinite else { return samples }
        let scale = Float(peak) / current
        return samples.map { $0 * scale }
    }

    /// 首尾各 `fadeCount` 个采样线性淡入淡出：第一个和最后一个采样正好为 0。
    static func fadeEdges(_ samples: inout [Float], fadeCount: Int) {
        guard fadeCount > 0, !samples.isEmpty else { return }
        let last = samples.count - 1
        let fade = Float(fadeCount)
        for index in 0..<min(fadeCount, samples.count) {
            let gain = Float(index) / fade
            samples[index] *= gain
            samples[last - index] *= gain
        }
    }

    /// 把一段比循环长 `overlap` 个采样的素材折成长度 `loopCount` 的无缝循环：
    /// 多出来的尾巴用等功率交叉（sin / cos，两者平方和恒为 1，响度不塌陷）叠回开头。
    /// 折完以后，第 0 个采样正好接在第 `loopCount − 1` 个后面，接缝处是连续的。
    static func foldedLoop(_ samples: [Float], loopCount: Int) -> [Float] {
        guard loopCount > 0, samples.count >= loopCount else { return samples }
        var loop = Array(samples[0..<loopCount])
        let overlap = min(samples.count - loopCount, loopCount)
        guard overlap > 0 else { return loop }
        for index in 0..<overlap {
            // 四分之一个周期（π/2）内从「全是尾巴」过渡到「全是开头」。
            let angle = Double.pi / 2 * Double(index) / Double(overlap)
            loop[index] = Float(Double(samples[index]) * sin(angle) + Double(samples[loopCount + index]) * cos(angle))
        }
        return loop
    }

    /// 滤波器能安全使用的频率范围。
    ///
    /// 上限取奈奎斯特频率（采样率的一半）的 90%：RBJ 公式在 w0 → π 时 sin(w0) → 0，
    /// 带通会退化成静音；测试里用 8000 Hz 低采样率时，6000 Hz 的高音也会落到这里被夹住。
    /// 下限 1 Hz 只为避开 w0 = 0 处的退化，低于它的滤波没有听觉意义。
    static func clampedFilterFrequency(_ frequency: Double, sampleRate: Double) -> Double {
        let nyquist = sampleRate / 2
        guard frequency.isFinite else { return nyquist * 0.9 }
        return min(max(frequency, 1), nyquist * 0.9)
    }
}

/// RBJ 音频 EQ 食谱（Robert Bristow-Johnson, "Cookbook formulae for audio EQ biquad filter coefficients"）
/// 里的低通 / 高通 / 带通（恒定 0 dB 峰值增益）。直接 I 型，状态用 Double。
///
/// 扫频时每个采样调一次 `retune`：只换系数、不清状态，所以中心频率移动时不会咔哒。
nonisolated struct Biquad: Sendable {
    nonisolated enum Kind: Sendable {
        case lowpass, highpass, bandpass
    }

    /// 巴特沃斯（最平坦）二阶的 Q = 1/√2。只用于「只要一个转折点、不要共振峰」的低通 / 高通。
    static let butterworthQ = 1 / 2.0.squareRoot()

    let kind: Kind
    private var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    init(kind: Kind, frequency: Double, q: Double, sampleRate: Double) {
        self.kind = kind
        retune(frequency: frequency, q: q, sampleRate: sampleRate)
    }

    /// 换频率与 Q，保留滤波器内部状态。
    mutating func retune(frequency: Double, q: Double, sampleRate: Double) {
        let frequency = SoundSynthesis.clampedFilterFrequency(frequency, sampleRate: sampleRate)
        let w0 = 2 * Double.pi * frequency / sampleRate
        let cosW0 = cos(w0)
        let alpha = sin(w0) / (2 * max(q, Double.ulpOfOne))
        let a0 = 1 + alpha
        let (n0, n1, n2): (Double, Double, Double)
        switch kind {
        case .lowpass:
            n0 = (1 - cosW0) / 2
            n1 = 1 - cosW0
            n2 = n0
        case .highpass:
            n0 = (1 + cosW0) / 2
            n1 = -(1 + cosW0)
            n2 = n0
        case .bandpass:
            n0 = alpha
            n1 = 0
            n2 = -alpha
        }
        b0 = n0 / a0
        b1 = n1 / a0
        b2 = n2 / a0
        a1 = -2 * cosW0 / a0
        a2 = (1 - alpha) / a0
    }

    mutating func process(_ input: Double) -> Double {
        let output = b0 * input + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1
        x1 = input
        y2 = y1
        y1 = output
        return output
    }

    mutating func process(_ samples: [Float]) -> [Float] {
        var output = [Float](repeating: 0, count: samples.count)
        for index in samples.indices {
            output[index] = Float(process(Double(samples[index])))
        }
        return output
    }
}

/// 相位累加的正弦振荡器。相位以「周期」为单位存在 0…1 里，长时间运行也不会丢精度。
/// 频率可以每个采样变（音高下滑），波形依然连续。
nonisolated struct SineOscillator: Sendable {
    /// 当前相位，单位是周期（0…1）。
    private(set) var phase: Double

    init(phase: Double = 0) {
        self.phase = phase - phase.rounded(.down)
    }

    /// 输出当前采样，再往前走一个采样。
    mutating func next(frequency: Double, sampleRate: Double) -> Double {
        let value = sin(2 * Double.pi * phase)
        phase += frequency / sampleRate
        phase -= phase.rounded(.down)
        return value
    }
}

/// 指数衰减，减去终点处的残值后重新归一：起点为 1，正好在 `length` 秒落到 0。
/// 纯指数永远到不了 0，硬截断会在结尾留一个台阶（咔哒）；这样处理不需要再加任何淡出时长。
nonisolated struct DecayToSilence: Sendable {
    private var level = 1.0
    private let step: Double
    private let floor: Double

    init(decay: Double, length: Double, sampleRate: Double) {
        let decay = max(decay, Double.ulpOfOne)
        step = exp(-1 / (decay * sampleRate))
        floor = exp(-max(0, length) / decay)
    }

    mutating func next() -> Double {
        let value = floor < 1 ? max(0, (level - floor) / (1 - floor)) : 0
        level *= step
        return value
    }
}

/// 慢变的随机值（0…1）：每秒换 `rate` 次目标，中间用 smoothstep（3p² − 2p³）平滑过渡。
/// 用来做纸纤维、皮面的不规则颗粒感——比固定频率的正弦调制更像真东西。
nonisolated struct ValueNoise: Sendable {
    private var generator: SeededRandomNumberGenerator
    private var from: Double
    private var to: Double
    private var position = 0.0

    init(seed: UInt64) {
        generator = SeededRandomNumberGenerator(seed: seed)
        from = generator.unitInterval()
        to = generator.unitInterval()
    }

    mutating func next(rate: Double, sampleRate: Double) -> Double {
        let p = position
        let value = from + (to - from) * p * p * (3 - 2 * p)
        position += max(0, rate) / sampleRate
        while position >= 1 {
            position -= 1
            from = to
            to = generator.unitInterval()
        }
        return value
    }
}
