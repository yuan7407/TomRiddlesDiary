//
//  SoundSynthesisTests.swift
//  所属：测试（Sound 层的程序化合成：一次性音效与背景循环）
//
//  这些测试守什么：
//  · 每个真实配置（`SoundFeel`）里的音效都能渲染出有限、不削波、峰值正好落在配方要求的位置，
//    而且第一个和最后一个采样都是 0——端点不咔哒；
//  · 翻开 / 合上本子的闷响正好排在封面动画的时长上（声音在动画开头起，闷响和落定的触感同一刻），
//    合上时那口气在闷响之前；时长只引用 `CoverLook.Motion`，不另存一份；
//  · 同一个种子永远同样的声音（可复现），不同种子不同（每次播放略有变化）；
//  · 背景循环长度精确、首尾接缝处的跳变不大于循环内部任何相邻两个采样之差——也就是接缝听不出来；
//  · 量化后的频率在循环里正好走完整数个周期。
//  「好不好听、音量合不合适」机器判断不了，只能在 Duo 真机上听。
//  结构性检查用 8000 Hz 低采样率，Debug 构建下也跑得快；高于奈奎斯特的频率会被夹住，不影响这些性质。
//
import XCTest
@testable import TomRiddlesDiary

nonisolated final class SoundSynthesisTests: XCTestCase {
    private let sampleRate = 8000.0

    private func peak(_ samples: [Float]) -> Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    func testEveryCueIsFiniteAtItsPeakAndSilentAtBothEnds() {
        for cue in SoundCue.allCases {
            let recipe = SoundFeel.recipe(for: cue)
            let samples = recipe.render(sampleRate: sampleRate, seed: 7)
            XCTAssertFalse(samples.isEmpty, "\(cue) 渲染出来是空的")
            XCTAssertTrue(samples.allSatisfy(\.isFinite), "\(cue) 里出现了 NaN 或无穷")
            let peak = peak(samples)
            XCTAssertLessThanOrEqual(peak, 1, "\(cue) 削波了")
            XCTAssertEqual(20 * log10(Double(peak)), recipe.peakDb, accuracy: 0.1, "\(cue) 的峰值没落在配方要求的位置")
            XCTAssertEqual(samples.first ?? 1, 0, accuracy: 1e-6, "\(cue) 开头会咔哒")
            XCTAssertEqual(samples.last ?? 1, 0, accuracy: 1e-6, "\(cue) 结尾会咔哒")
        }
    }

    func testCoverSoundsThumpWhenTheCoverLands() {
        func thumps(_ recipe: SoundRecipe) -> [Double] {
            recipe.layers.compactMap { layer in
                if case .thump(let thump) = layer { thump.offsetSeconds } else { nil }
            }
        }
        XCTAssertEqual(thumps(SoundFeel.bookOpen), [CoverLook.Motion.finishOpenDuration], "翻开的闷响要落在封面转完的那一刻")
        XCTAssertEqual(thumps(SoundFeel.bookClose), [CoverLook.Motion.closeDuration], "合上的闷响要落在封面合拢的那一刻")
        for layer in SoundFeel.bookClose.layers {
            XCTAssertLessThanOrEqual(layer.offsetSeconds, CoverLook.Motion.closeDuration, "合上时没有哪一层晚于闷响才起")
            XCTAssertGreaterThanOrEqual(layer.offsetSeconds, 0)
        }
    }
    func testSameSeedRepeatsAndDifferentSeedVaries() {
        for cue in SoundCue.allCases {
            let recipe = SoundFeel.recipe(for: cue)
            let first = recipe.render(sampleRate: sampleRate, seed: 11)
            XCTAssertEqual(first, recipe.render(sampleRate: sampleRate, seed: 11), "\(cue)：同一个种子必须得到同样的声音")
            XCTAssertNotEqual(first, recipe.render(sampleRate: sampleRate, seed: 12), "\(cue)：换个种子应该略有不同")
        }
    }

    func testAmbientLoopHasExactLengthAndAnInaudibleSeam() {
        let recipe = SoundFeel.ambient
        let loop = recipe.render(sampleRate: sampleRate, seed: 3)
        XCTAssertEqual(loop.count, Int((recipe.loopSeconds * sampleRate).rounded()))
        XCTAssertTrue(loop.allSatisfy(\.isFinite))
        XCTAssertEqual(20 * log10(Double(peak(loop))), recipe.peakDb, accuracy: 0.1)
        var largestStep: Float = 0
        for index in 1..<loop.count {
            largestStep = max(largestStep, abs(loop[index] - loop[index - 1]))
        }
        let seam = abs(loop[0] - loop[loop.count - 1])
        XCTAssertLessThanOrEqual(seam, largestStep, "循环接头处的跳变比循环内部任何一步都大，会听出接缝")
        XCTAssertEqual(loop, recipe.render(sampleRate: sampleRate, seed: 3), "同一个种子必须得到同样的循环")
    }

    func testQuantizedFrequencyCompletesWholeCyclesInTheLoop() {
        let seconds = 32.0
        for frequency in [73.42, 110 * SoundSynthesis.rate(fromCents: 3), 1 / 10.67, 1046.5] {
            let quantized = SoundSynthesis.quantizedToWholeCycles(frequency, over: seconds)
            let cycles = quantized * seconds
            XCTAssertEqual(cycles, cycles.rounded(), accuracy: 1e-9, "\(frequency) Hz 量化后不是整数个周期")
            XCTAssertEqual(quantized, frequency, accuracy: 0.5 / seconds, "量化最多挪半个周期 / 循环长度")
        }
        // 振荡器走完一整个循环后回到起点相位。
        let count = Int(seconds * sampleRate)
        let frequency = SoundSynthesis.quantizedToWholeCycles(73.42, over: seconds)
        var oscillator = SineOscillator(phase: 0.3)
        for _ in 0..<count {
            _ = oscillator.next(frequency: frequency, sampleRate: sampleRate)
        }
        XCTAssertEqual(oscillator.phase, 0.3, accuracy: 1e-6)
    }

    func testDecibelAndCentConversions() {
        XCTAssertEqual(SoundSynthesis.gain(fromDecibels: 0), 1, accuracy: 1e-12)
        XCTAssertEqual(SoundSynthesis.gain(fromDecibels: -20), 0.1, accuracy: 1e-12)
        XCTAssertEqual(SoundSynthesis.rate(fromCents: 1200), 2, accuracy: 1e-12)
        XCTAssertEqual(SoundSynthesis.rate(fromCents: -1200), 0.5, accuracy: 1e-12)
    }
}
