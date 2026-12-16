//
//  PenScratchTests.swift
//  所属：测试（Sound 层的写字声：他回应的整条笔声、你写字的循环素材与笔速跟随）
//
//  这些测试守什么：
//  · 他的笔声和笔画时间轴一致：总长对得上，笔间停顿里完全无声，每一笔里有声；
//    从半中间开始时，已经写完的笔不出声、时间从 0 重新算（和 `HapticScoreTests` 同一套两笔夹具）；
//  · 分段渲染：段只在两笔之间切、首尾相接盖满剩下的回应，接起来和整条一次算出来的每一笔一样响；
//    晚到的一段只丢掉已经过去的那几帧，没晚就原样接在上一段后面；
//  · 压感重的笔更响——画面上的粗细和耳朵里的轻重是同一个数；
//  · 循环素材长度精确、首尾接缝听不出来；
//  · 笔速跟随：停着为 0、抬笔归 0、写到平均速度接近满音量、越快越响，而且有平滑，不会一下跳满；
//  · 真实配置里「满音量的笔速」和「一个字高多少点」引用的是手感配置，不是另抄的一份。
//  「像不像钢笔在纸上」机器判断不了，只能真机上听。用 8000 Hz 低采样率，Debug 构建下也跑得快。
//
import XCTest
@testable import TomRiddlesDiary

nonisolated final class PenScratchTests: XCTestCase {
    private let sampleRate = 8000.0

    private let configuration = PenScratchConfiguration(
        textureSeconds: 0.5,
        textureVariants: 2,
        bandHz: 2000,
        q: 0.9,
        highpassHz: 500,
        grainRate: 180,
        grainDepth: 0.5,
        pressureGainDb: -10 ... 0,
        pitchJitterCents: 0,
        gainJitterDb: 0,
        tapGainDb: -14,
        tapSeconds: 0.003,
        edgeFadeSeconds: 0.005,
        peakDb: -6
    )

    private let follower = PenScratchFollowerConfiguration(
        silentBelow: 0.3,
        fullAt: 7.5,
        attackSeconds: 0.02,
        releaseSeconds: 0.08,
        pointsPerGlyphHeight: 34
    )

    private func stroke(duration: TimeInterval, pause: TimeInterval, pressure: Double = 0.5) -> TimedStroke {
        TimedStroke(
            samples: [
                StrokeSample(point: Point2D(x: 0, y: 0), pressure: pressure),
                StrokeSample(point: Point2D(x: 10, y: 0), pressure: pressure),
            ],
            duration: duration,
            pauseBefore: pause
        )
    }

    /// 0…0.4 秒第一笔，0.4…0.9 秒抬笔停顿，0.9…1.5 秒第二笔。
    private var twoStrokes: StrokeSequence {
        StrokeSequence(strokes: [stroke(duration: 0.4, pause: 0), stroke(duration: 0.6, pause: 0.5)])
    }

    private func rms(_ samples: [Float], from start: TimeInterval, to end: TimeInterval) -> Double {
        let first = Int(start * sampleRate)
        let last = min(samples.count, Int(end * sampleRate))
        guard last > first else { return 0 }
        let energy = samples[first..<last].reduce(0.0) { $0 + Double($1) * Double($1) }
        return (energy / Double(last - first)).squareRoot()
    }

    // MARK: 他的笔声

    func testTrackSpansTheWholeReply() {
        let sequence = twoStrokes
        let track = PenScratch.track(for: sequence, configuration: configuration, sampleRate: sampleRate, seed: 1)
        XCTAssertEqual(track.count, Int((sequence.totalDuration * sampleRate).rounded(.up)))
        XCTAssertTrue(track.allSatisfy { $0.isFinite && abs($0) <= 1 })
    }

    func testPausesAreSilentAndStrokesAreHeard() {
        let track = PenScratch.track(for: twoStrokes, configuration: configuration, sampleRate: sampleRate, seed: 1)
        XCTAssertEqual(rms(track, from: 0.4 + configuration.edgeFadeSeconds, to: 0.9), 0, accuracy: 1e-9, "0.4…0.9 秒是抬笔停顿，应该完全无声")
        XCTAssertGreaterThan(rms(track, from: 0.1, to: 0.3), 0, "第一笔写的时候应该有声")
        XCTAssertGreaterThan(rms(track, from: 1.0, to: 1.4), 0, "第二笔写的时候应该有声")
    }

    func testStartingPartWayDropsFinishedStrokesAndRebasesTime() {
        let sequence = twoStrokes
        // 第 0.5 秒：第一笔早写完了，第二笔 0.4 秒后（0.9 秒处）落下。
        let track = PenScratch.track(for: sequence, startingAt: 0.5, configuration: configuration, sampleRate: sampleRate, seed: 1)
        XCTAssertEqual(track.count, Int(((sequence.totalDuration - 0.5) * sampleRate).rounded(.up)))
        XCTAssertEqual(rms(track, from: 0, to: 0.39), 0, accuracy: 1e-9, "写完的第一笔不该再出声")
        XCTAssertGreaterThan(rms(track, from: 0.5, to: 0.9), 0, "第二笔要按新的时间零点出声")
        XCTAssertTrue(
            PenScratch.track(for: sequence, startingAt: 9, configuration: configuration, sampleRate: sampleRate, seed: 1).isEmpty,
            "全写完了就什么都没有"
        )
    }

    /// 0…0.4 秒第一笔，0.9…1.5 秒第二笔，1.7…2.0 秒第三笔。
    private var threeStrokes: StrokeSequence {
        StrokeSequence(strokes: [
            stroke(duration: 0.4, pause: 0),
            stroke(duration: 0.6, pause: 0.5),
            stroke(duration: 0.3, pause: 0.2),
        ])
    }
    func testSegmentsEndOnlyWhereAStrokeFinishesAndReachTheEnd() {
        let sequence = threeStrokes
        let ends = PenScratch.segmentEnds(for: sequence, from: 0, minimumSeconds: 0.5)
        XCTAssertEqual(ends.count, 2)
        XCTAssertEqual(ends[0], 1.5, accuracy: 1e-9, "第一笔只有 0.4 秒，不够一段，这一段到第二笔写完为止")
        XCTAssertEqual(ends[1], sequence.totalDuration, accuracy: 1e-9, "最后一段到结尾")
        XCTAssertEqual(PenScratch.segmentEnds(for: sequence, from: 0, minimumSeconds: 0).count, 3, "不限长度时每一笔一段")
        let late = PenScratch.segmentEnds(for: sequence, from: 0.5, minimumSeconds: 0)
        XCTAssertEqual(late.first ?? 0, 1.5, accuracy: 1e-9, "从第 0.5 秒开始时，写完的第一笔不再算一段")
        XCTAssertTrue(PenScratch.segmentEnds(for: sequence, from: 9, minimumSeconds: 0.5).isEmpty, "全写完了就没有段")
    }
    func testSegmentedTrackSoundsLikeTheWholeTrack() {
        let sequence = threeStrokes
        let whole = PenScratch.track(for: sequence, configuration: configuration, sampleRate: sampleRate, seed: 3)
        var joined: [Float] = []
        var from: TimeInterval = 0
        let ends = PenScratch.segmentEnds(for: sequence, from: 0, minimumSeconds: 0)
        for end in ends {
            joined += PenScratch.track(
                for: sequence, startingAt: from, until: end,
                configuration: configuration, sampleRate: sampleRate, seed: 3
            )
            from = end
        }
        // 每段的长度各自向上取整，接起来最多比整条多几个采样（远小于一毫秒）。
        XCTAssertEqual(joined.count, whole.count, accuracy: ends.count)
        for (start, end) in [(0.0, 0.4), (0.9, 1.5), (1.7, 2.0)] {
            let expected = rms(whole, from: start, to: end)
            XCTAssertEqual(rms(joined, from: start, to: end), expected, accuracy: expected * 0.01, "\(start)…\(end) 秒那一笔分段后响度变了")
        }
        XCTAssertEqual(rms(joined, from: 0.4 + configuration.edgeFadeSeconds, to: 0.9), 0, accuracy: 1e-9, "停顿里仍然无声")
    }
    func testRemainderKeepsAnEarlySegmentAndDropsWhatHasPassed() {
        let rate = 100.0
        let samples = [Float](repeating: 0.5, count: 100)
        XCTAssertEqual(
            PenScratch.remainder(of: samples, renderedFrom: 2, at: 1.5, sampleRate: rate, edgeFadeSeconds: 0.05),
            samples,
            "还没到这段的起点：原样接在上一段后面，不淡、不丢"
        )
        // 0.25 秒在二进制里是精确的，帧数不受浮点舍入影响。
        let late = PenScratch.remainder(of: samples, renderedFrom: 2, at: 2.25, sampleRate: rate, edgeFadeSeconds: 0.05)
        XCTAssertEqual(late.count, 75, "晚了 0.25 秒就丢掉 25 帧")
        XCTAssertEqual(late.first ?? 1, 0, "从半中间接上时开头淡入，不咔哒")
        XCTAssertEqual(late[50], 0.5, "中间不受影响")
        XCTAssertTrue(PenScratch.remainder(of: samples, renderedFrom: 2, at: 3.5, sampleRate: rate, edgeFadeSeconds: 0.05).isEmpty)
    }
    func testHeavierStrokesSoundLouder() {
        let sequence = StrokeSequence(strokes: [
            stroke(duration: 0.4, pause: 0, pressure: 0.1),
            stroke(duration: 0.4, pause: 0.2, pressure: 0.9),
        ])
        let track = PenScratch.track(for: sequence, configuration: configuration, sampleRate: sampleRate, seed: 5)
        XCTAssertLessThan(rms(track, from: 0, to: 0.4), rms(track, from: 0.6, to: 1.0), "压感重的那一笔应该更响")
    }

    func testShippedSettingsProduceAUsableTrack() {
        let track = PenScratch.track(for: twoStrokes, configuration: SoundFeel.penScratch, sampleRate: sampleRate, seed: 2)
        XCTAssertFalse(track.isEmpty)
        XCTAssertTrue(track.allSatisfy { $0.isFinite && abs($0) <= 1 })
        XCTAssertEqual(track, PenScratch.track(for: twoStrokes, configuration: SoundFeel.penScratch, sampleRate: sampleRate, seed: 2))
    }

    // MARK: 你写字的循环素材

    func testTextureLoopsWithoutASeamAndVariantsDiffer() {
        let texture = PenScratch.texture(variant: 0, configuration: configuration, sampleRate: sampleRate, seed: 9)
        XCTAssertEqual(texture.count, Int((configuration.textureSeconds * sampleRate).rounded(.up)))
        XCTAssertTrue(texture.allSatisfy(\.isFinite))
        var largestStep: Float = 0
        for index in 1..<texture.count {
            largestStep = max(largestStep, abs(texture[index] - texture[index - 1]))
        }
        XCTAssertLessThanOrEqual(abs(texture[0] - texture[texture.count - 1]), largestStep, "循环接头处会听出接缝")
        XCTAssertNotEqual(texture, PenScratch.texture(variant: 1, configuration: configuration, sampleRate: sampleRate, seed: 9))
    }

    // MARK: 笔速跟随

    /// 以每秒 `speed` 个字高的速度移动 `events` 次（每次间隔 `interval` 秒），返回最后的音量。
    private func gainAfterMoving(
        _ subject: inout PenScratchFollower,
        speed: Double,
        events: Int,
        interval: TimeInterval = 1.0 / 120
    ) -> Double {
        let origin = ContinuousClock.now
        var x = 0.0
        var gain = subject.gain(after: .began(Point2D(x: x, y: 0), origin))
        for event in 1...events {
            x += speed * follower.pointsPerGlyphHeight * interval
            gain = subject.gain(after: .moved(Point2D(x: x, y: 0), origin.advanced(by: .seconds(interval * Double(event)))))
        }
        return gain
    }

    func testRestingAndLiftedPenAreSilent() {
        var subject = PenScratchFollower(configuration: follower)
        XCTAssertEqual(subject.gain(after: .began(Point2D(x: 0, y: 0), .now)), 0)
        XCTAssertEqual(gainAfterMoving(&subject, speed: 0.1, events: 30), 0, "慢于 silentBelow 不出声")
        _ = gainAfterMoving(&subject, speed: 9, events: 30)
        XCTAssertEqual(subject.gain(after: .ended), 0, "抬笔立刻归零")
    }

    func testWritingAtFullSpeedReachesFullVolumeButNotInOneEvent() {
        var subject = PenScratchFollower(configuration: follower)
        let first = gainAfterMoving(&subject, speed: follower.fullAt, events: 1)
        XCTAssertGreaterThan(first, 0)
        XCTAssertLessThan(first, 0.9, "有平滑：一次移动不应该直接跳到满音量")
        var settled = PenScratchFollower(configuration: follower)
        XCTAssertEqual(gainAfterMoving(&settled, speed: follower.fullAt, events: 60), 1, accuracy: 0.01)
        var faster = PenScratchFollower(configuration: follower)
        XCTAssertEqual(gainAfterMoving(&faster, speed: follower.fullAt * 2, events: 60), 1, accuracy: 0.01, "超过满音量的速度不会更响")
    }

    func testFasterWritingIsNeverQuieter() {
        var previous = 0.0
        for speed in [0.1, 0.5, 1, 2, 4, 7.5, 12] {
            var subject = PenScratchFollower(configuration: follower)
            let gain = gainAfterMoving(&subject, speed: speed, events: 6)
            XCTAssertGreaterThanOrEqual(gain, previous, "笔速 \(speed) 字高/秒时反而更轻了")
            previous = gain
        }
    }

    func testShippedFollowerReferencesTheHandwritingFeel() {
        XCTAssertEqual(SoundFeel.penFollower.fullAt, HandwritingFeel.inkLengthPerSecondInReferenceScales)
        XCTAssertEqual(SoundFeel.penFollower.pointsPerGlyphHeight, HandwritingFeel.referenceGlyphHeightInPoints)
    }
}
