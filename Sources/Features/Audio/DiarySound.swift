//
//  DiarySound.swift
//  模块：Features/Audio（播放层；依赖 AVFoundation。只有这个目录碰 AVFoundation）
//
//  文件职责：日记本的全部声音——翻开、合上、翻页、冥想盆的开合与小画的铃音，
//  你写字时跟着笔速走的擦纸声，他逐笔写字时和笔画同步的擦纸声，还有隐约的背景乐。
//  合成在 `Sources/Sound`（纯逻辑），参数在 `SoundFeel`；这里只管播放、混音和系统事件。
//
//  为什么会话类别用 `.ambient`：
//  · 跟着手机的响铃/静音键走：拨到静音就全部无声，不用另做一个「静音」才能安静；
//  · 和别的 App 的声音混着放：你边听歌边写日记，歌不会被它停掉；
//  · 不需要后台音频权限，也不需要改 Info.plist。
//  别的 App 正在放声音时（`secondaryAudioShouldBeSilencedHint`），背景乐让开，音效照常响。
//
//  为什么失败时只在 DEBUG 打日志、不往纸上写提示（和 `WritingHaptics` 同一个理由）：
//  声音不是信息的唯一通道——他写的字在纸上，翻页看得见。引擎起不来、被系统收回、
//  会话被打断，都不是用户需要处理的事，所以不提示；DEBUG 里打一行 `[声音]`，免得调的时候以为代码没跑。
//
//  开关：`setEnabled(_:)` 存进 `SoundPreference`，关掉时整个引擎停下。界面在冥想盆最后一页的「声音 开着 / 关着」
//  （2026-12-17 接上；纸上不放控件，决策 20），`DiaryPageView` 把那两行绑到 `isEnabled` / `setEnabled(_:)`。
//
//  他的笔声怎么和笔画对齐：音轨由回应的笔画算出来（`PenScratch.track`，和 `HapticScore`、
//  `StrokeReplayTimeline` 用同一种时钟累加）。整条一次算完才开播的话，算的那段时间里写下的头几笔是哑的
//  （Debug 构建里尤其明显），所以分段算：段只在两笔之间切（`PenScratch.segmentEnds`），
//  第一段算好就开播，后面每段在前一段播着时算好、排在它后面无缝接上；
//  哪一段算好时已经晚了，就按「他现在写到第几秒」丢掉过去的那几帧再接（`PenScratch.remainder`）。
//  你落笔打断他时 `playback` 变成 `.frozen`，`DiaryPageView` 调 `stopReplyScratch()`。
//
//  小画的铃音（2026-12-17 改）：跟着他这段回应排，在小画第一笔落墨那一刻响（`playReplyScratch` 的 `vignetteStartsAt`）。
//  原先在回应开写时就响，可小画是这段的最后几笔，铃音比画早了整段字的时间；你中途落笔打断，铃音也已经为一幅
//  不会出现的画响过了（冥想盆后续审阅）。现在换一段、停笔（打断、写完、沉下去）都会取消还没响的铃音。
//  冥想盆开着时回应先攒着、关上才开写（2026-12-16 用户选 B，`DiaryPageModel.pensieveClosed`），铃音也就跟着关上之后的起播时刻走。
//

import AVFoundation
import Foundation
import Observation

/// 日记本的声音。`DiaryPageView` 持有一份，按界面事件调用。
@MainActor
@Observable
final class DiarySound {
    /// 声音开着没有。只能经 `setEnabled(_:)` 改，改了就存下来。
    private(set) var isEnabled: Bool
    @ObservationIgnored private let defaults: UserDefaults
    /// 播放时的随机（音高、增益、挑哪段笔声）。种子每次启动取一次，所以每次启动的细节都不同。
    @ObservationIgnored private var random = SeededRandomNumberGenerator(seed: UInt64.random(in: .min ... .max))
    @ObservationIgnored private var startRequested = false
    @ObservationIgnored private var graph: Graph?
    @ObservationIgnored private var cueBuffers: [SoundCue: AVAudioPCMBuffer] = [:]
    /// 笔声循环素材保留原始采样：每一笔从随机位置开头，要从数组里切出开头那一截。
    @ObservationIgnored private var penTextures: [[Float]] = []
    @ObservationIgnored private var penBuffers: [AVAudioPCMBuffer] = []
    @ObservationIgnored private var ambientBuffer: AVAudioPCMBuffer?
    /// App 在前台。进后台时整个停下，回来再接上。
    @ObservationIgnored private var isInForeground = true
    /// 会话被系统打断（来电、闹钟）。打断期间引擎是停的。
    @ObservationIgnored private var isInterrupted = false
    /// 别的 App 正在放声音：背景乐让开。
    @ObservationIgnored private var othersArePlaying = false
    @ObservationIgnored private var nextVoice = 0
    @ObservationIgnored private var ambientFade: Task<Void, Never>?
    /// 他这段回应：音轨、起点和种子。从后台回来、引擎重启后要从当前进度接上，所以记着。
    @ObservationIgnored private var currentReply: (sequence: StrokeSequence, since: ContinuousClock.Instant, seed: UInt64)?
    /// 每次换一段回应（或停掉）加一。渲染完发现代号变了，就是过期的结果，丢掉。
    @ObservationIgnored private var replyGeneration = 0
    @ObservationIgnored private var replyRender: Task<Void, Never>?
    @ObservationIgnored private var replyStop: Task<Void, Never>?
    /// 等着在小画第一笔那一刻响的铃音。换一段回应或停笔时取消。
    @ObservationIgnored private var vignetteChime: Task<Void, Never>?
    @ObservationIgnored private var follower = PenScratchFollower(configuration: SoundFeel.penFollower)
    /// 笔最后一次报上来的位置和时刻；抬笔后为 nil。
    @ObservationIgnored private var lastPen: (point: Point2D, time: ContinuousClock.Instant)?
    @ObservationIgnored private var penRelease: Task<Void, Never>?
    @ObservationIgnored private var penStillWatch: Task<Void, Never>?
    @ObservationIgnored private var observers: [Task<Void, Never>] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = SoundPreference.load(from: defaults, default: SoundFeel.enabledByDefault)
    }

    // MARK: 开关
    /// 打开或关掉全部声音，并记住（冥想盆设置页的开关接这里）。关掉时引擎停下，打开时背景乐重新淡入。
    func setEnabled(_ on: Bool) {
        guard on != isEnabled else { return }
        isEnabled = on
        SoundPreference.save(on, to: defaults)
        if on { resume() } else { halt() }
    }

    // MARK: 启动与系统事件
    /// 准备声音：设好会话、在后台合成素材、搭好混音图、淡入背景乐。重复调用只有第一次生效。
    /// 音效和笔声先合成好先能响；背景乐算得慢，算好了再淡入（见 `SoundBank` 文件头）。
    func start() async {
        guard !startRequested else { return }
        startRequested = true
        activateSession()
        othersArePlaying = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        observeSystem()
        let bankSeed = random.next()
        let bank = await Task.detached(priority: .utility) { SoundBankSamples.render(seed: bankSeed) }.value
        cueBuffers = bank.cues.compactMapValues { SoundBank.buffer(from: $0) }
        penTextures = bank.penTextures
        penBuffers = bank.penTextures.compactMap { SoundBank.buffer(from: $0) }
        graph = Graph()
        resume()
        let ambientSeed = random.next()
        let loop = await Task.detached(priority: .utility) { SoundBankSamples.renderAmbient(seed: ambientSeed) }.value
        ambientBuffer = SoundBank.buffer(from: loop)
        updateAmbient()
    }

    /// App 回到前台。
    func sceneBecameActive() {
        isInForeground = true
        // 打断结束的通知不保证会来（Apple 的文档这么说）；回到前台就当打断已经过去。
        isInterrupted = false
        activateSession()
        resume()
    }

    /// App 进了后台：全部停下（`.ambient` 不在后台出声，停下也省电）。
    func sceneWentBackground() {
        isInForeground = false
        halt()
    }

    // MARK: 音效
    /// 播一次音效。每次音高和音量都略有随机，同一声翻页不会听起来像录好的一段在重放。
    /// 素材还没合成好、或声音关着时什么都不做。
    func play(_ cue: SoundCue) {
        guard let graph, let buffer = cueBuffers[cue], !graph.voices.isEmpty, ensureEngineRunning() else { return }
        // 轮流用几个声部：连续翻几页时，前一声不会被下一声掐断。
        let voice = graph.voices[nextVoice % graph.voices.count]
        nextVoice = (nextVoice + 1) % graph.voices.count
        voice.player.stop()
        voice.speed.rate = Float(SoundSynthesis.rate(fromCents: jitter(SoundFeel.Mix.oneShotPitchJitterCents)))
        voice.player.volume = Float(SoundSynthesis.gain(
            fromDecibels: SoundFeel.Mix.effectsGainDb + jitter(SoundFeel.Mix.oneShotGainJitterDb)
        ))
        voice.player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        voice.player.play()
    }

    // MARK: 他写字
    /// 他开始逐笔写这段回应（`since` 是他落下第一笔的时刻）。再次调用会换成新的一段。
    /// - Parameter vignetteStartsAt: 这段里小画第一笔落墨的时刻（相对 `since` 的秒数）。给了就在那一刻响小画的铃音；nil = 没有小画。
    func playReplyScratch(_ sequence: StrokeSequence, since: ContinuousClock.Instant, vignetteStartsAt: TimeInterval? = nil) {
        replyGeneration &+= 1
        replyRender?.cancel()
        replyStop?.cancel()
        graph?.reply.stop()
        currentReply = (sequence, since, random.next())
        scheduleCurrentReply()
        scheduleVignetteChime(at: vignetteStartsAt.map { since + .seconds($0) })
    }

    /// 他停笔了（被你打断、写完、沉进纸里）：很短地收掉，不咔哒。还没响的小画铃音一起取消。
    func stopReplyScratch() {
        replyGeneration &+= 1
        currentReply = nil
        vignetteChime?.cancel()
        vignetteChime = nil
        replyRender?.cancel()
        guard let graph, graph.reply.isPlaying else { return }
        replyStop?.cancel()
        replyStop = Task {
            if await ramp(graph.reply, to: 0, over: SoundFeel.Mix.scratchStopFadeSeconds) { graph.reply.stop() }
        }
    }

    // MARK: 你写字
    /// 你的笔动了（`HandwritingCanvas.onPenMotion`）。擦纸声的音量跟着笔速走。
    /// 每一笔随机挑一段素材、从随机位置开始、音高略偏，连写几笔也听不出是同一段在循环。
    func penMoved(_ motion: PenMotion) {
        let gain = follower.gain(after: motion)
        switch motion {
        case .began(let point, let time):
            lastPen = (point, time)
            startPenLoop()
            setPenVolume(gain)
            watchForStillPen()
        case .moved(let point, let time):
            lastPen = (point, time)
            setPenVolume(gain)
        case .ended:
            lastPen = nil
            penStillWatch?.cancel()
            releasePen()
        }
    }

    // MARK: - 内部
    /// 混音图：背景乐、他的笔声直接进主混音器；你的笔声和每个音效声部各过一个变速器（随机音高用）。
    /// 媒体服务重置以后整个换一份新的（旧引擎和节点都作废了）。
    private final class Graph {
        let engine = AVAudioEngine()
        let ambient = AVAudioPlayerNode()
        let reply = AVAudioPlayerNode()
        let pen = AVAudioPlayerNode()
        let penSpeed = AVAudioUnitVarispeed()
        let voices: [(player: AVAudioPlayerNode, speed: AVAudioUnitVarispeed)]

        init() {
            voices = (0 ..< max(0, SoundFeel.Mix.effectVoices)).map { _ in (AVAudioPlayerNode(), AVAudioUnitVarispeed()) }
            let mixer = engine.mainMixerNode
            let format = SoundBank.format
            for node in [ambient, reply] {
                engine.attach(node)
                engine.connect(node, to: mixer, format: format)
            }
            for (player, speed) in [(player: pen, speed: penSpeed)] + voices {
                engine.attach(player)
                engine.attach(speed)
                engine.connect(player, to: speed, format: format)
                engine.connect(speed, to: mixer, format: format)
            }
            engine.prepare()
        }

        var players: [AVAudioPlayerNode] { [ambient, reply, pen] + voices.map(\.player) }
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient)
            try session.setActive(true)
        } catch {
            log("会话没能启用", error)
        }
    }

    /// 该出声、引擎也起得来时返回 true。
    private func ensureEngineRunning() -> Bool {
        guard isEnabled, isInForeground, !isInterrupted, let graph else { return false }
        if graph.engine.isRunning { return true }
        do {
            try graph.engine.start()
            return true
        } catch {
            log("引擎没能启动", error)
            return false
        }
    }

    /// 能出声的话接上：背景乐淡入，他还在写就从当前进度接上笔声。
    private func resume() {
        guard let graph, ensureEngineRunning() else { return }
        updateAmbient()
        if currentReply != nil, !graph.reply.isPlaying { scheduleCurrentReply() }
    }

    /// 全部停下（关掉声音、进后台）。
    private func halt() {
        cancelFades()
        guard let graph else { return }
        graph.players.forEach { $0.stop() }
        graph.engine.stop()
    }

    /// 引擎被系统停过（打断、换了输出设备）：节点上排好的播放都不作数了，清掉重排。
    private func restartAfterSystemStop() {
        cancelFades()
        graph?.players.forEach { $0.stop() }
        activateSession()
        resume()
    }

    private func cancelFades() {
        ambientFade?.cancel()
        replyRender?.cancel()
        replyStop?.cancel()
        penRelease?.cancel()
        penStillWatch?.cancel()
    }

    // MARK: 背景乐
    /// 背景乐该响就淡入，不该响就淡出后停。
    private func updateAmbient() {
        guard let graph else { return }
        let wanted = isEnabled && isInForeground && !isInterrupted && !othersArePlaying
        ambientFade?.cancel()
        if wanted, let ambientBuffer, ensureEngineRunning() {
            if !graph.ambient.isPlaying {
                graph.ambient.volume = 0
                graph.ambient.scheduleBuffer(ambientBuffer, at: nil, options: .loops, completionHandler: nil)
                graph.ambient.play()
            }
            let target = Float(SoundSynthesis.gain(fromDecibels: SoundFeel.Mix.ambientGainDb))
            ambientFade = Task { _ = await ramp(graph.ambient, to: target, over: SoundFeel.Mix.ambientFadeInSeconds) }
        } else if graph.ambient.isPlaying {
            ambientFade = Task {
                if await ramp(graph.ambient, to: 0, over: SoundFeel.Mix.ambientFadeOutSeconds) { graph.ambient.stop() }
            }
        }
    }

    // MARK: 小画的铃音
    /// 在 `moment` 那一刻响一次小画的铃音；nil 只取消上一段还没响的。
    /// 睡到那一刻用单调时钟（和 `ReplayPlayback` 同一种），已经过了就立刻响。那时声音关着或在后台，`play` 自己不出声。
    private func scheduleVignetteChime(at moment: ContinuousClock.Instant?) {
        vignetteChime?.cancel()
        vignetteChime = nil
        guard let moment else { return }
        vignetteChime = Task { [weak self] in
            do { try await Task.sleep(until: moment, clock: .continuous) } catch { return }
            self?.play(.vignette)
        }
    }

    // MARK: 他的笔声
    private func scheduleCurrentReply() {
        // 先停掉上一份还在算的：`resume()`（回到前台、重新打开声音）会在第一段还没算好、播放器还没开播时再排一份，
        // 两份循环拿着同一个代号都能过下面那道检查，后面每段都会排两遍，笔声越来越落后于笔画（sound 分支第二轮审阅）。
        // 取消后旧循环算完那一段会在 `Task.isCancelled` 那一眼上丢掉。
        replyRender?.cancel()
        guard let reply = currentReply, ensureEngineRunning() else { return }
        let generation = replyGeneration
        let sampleRate = SoundFeel.sampleRate
        replyRender = Task {
            var from = max(0, (ContinuousClock.now - reply.since).inSeconds)
            var started = false
            let ends = PenScratch.segmentEnds(
                for: reply.sequence,
                from: from,
                minimumSeconds: SoundFeel.Mix.replyRenderSegmentSeconds
            )
            for end in ends {
                let segmentStart = from
                from = end
                let samples = await Task.detached(priority: .userInitiated) {
                    PenScratch.track(
                        for: reply.sequence,
                        startingAt: segmentStart,
                        until: end,
                        configuration: SoundFeel.penScratch,
                        sampleRate: sampleRate,
                        seed: reply.seed
                    )
                }.value
                // 取消外层 Task 不会停下 detached 的渲染，只能算完以后看一眼。`cancelFades()`（打断、换输出设备）
                // 取消了这次但不换代号，`resume()` 紧接着会重新排一份；不看这一眼，旧的这份也会排上，同一段笔声重启两次。
                guard !Task.isCancelled, generation == replyGeneration, let graph, ensureEngineRunning() else { return }
                // 渲染花了时间：按他现在写到第几秒对齐。没晚就原样排在上一段后面；晚了就丢掉过去的那几帧。
                let rest = PenScratch.remainder(
                    of: samples,
                    renderedFrom: segmentStart,
                    at: (ContinuousClock.now - reply.since).inSeconds,
                    sampleRate: sampleRate,
                    edgeFadeSeconds: SoundFeel.edgeFadeSeconds
                )
                guard let buffer = SoundBank.buffer(from: rest) else { continue }
                if started {
                    queueReply(buffer, on: graph)
                } else {
                    playReply(buffer, on: graph)
                    started = true
                }
            }
        }
    }
    /// 第一段：从头排上并开播（放在 Task 外面：Task 里的 `scheduleBuffer` 会被解析成「等它播完」的异步版本）。
    private func playReply(_ buffer: AVAudioPCMBuffer, on graph: Graph) {
        graph.reply.stop()
        graph.reply.volume = Float(SoundSynthesis.gain(fromDecibels: SoundFeel.Mix.replyScratchGainDb))
        queueReply(buffer, on: graph)
        graph.reply.play()
    }
    /// 后面的段：排在已经排上的后面，播完上一段紧接着播，中间没有缝。同样放在 Task 外面（理由同上）。
    private func queueReply(_ buffer: AVAudioPCMBuffer, on graph: Graph) {
        graph.reply.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }
    // MARK: 你的笔声
    private func startPenLoop() {
        guard let graph, !penTextures.isEmpty, penTextures.count == penBuffers.count, ensureEngineRunning() else { return }
        penRelease?.cancel()
        let variant = Int(random.next() % UInt64(penTextures.count))
        let samples = penTextures[variant]
        guard !samples.isEmpty else { return }
        let start = Int(random.next() % UInt64(samples.count))
        graph.pen.stop()
        graph.penSpeed.rate = Float(SoundSynthesis.rate(fromCents: jitter(SoundFeel.penScratch.pitchJitterCents)))
        graph.pen.volume = 0
        // 从随机位置开头：先播这一份剩下的那截，再整份循环（素材本身首尾无缝，接上也无缝）。
        if start > 0, let head = SoundBank.buffer(from: Array(samples[start...])) {
            graph.pen.scheduleBuffer(head, at: nil, options: [], completionHandler: nil)
        }
        graph.pen.scheduleBuffer(penBuffers[variant], at: nil, options: .loops, completionHandler: nil)
        graph.pen.play()
    }

    private func setPenVolume(_ gain: Double) {
        guard let graph, graph.pen.isPlaying, lastPen != nil else { return }
        graph.pen.volume = Float(SoundSynthesis.gain(fromDecibels: SoundFeel.Mix.livePenGainDb) * gain)
    }

    /// 抬笔：按跟随器的回落时长收掉，再停。
    private func releasePen() {
        guard let graph, graph.pen.isPlaying else { return }
        penRelease?.cancel()
        penRelease = Task {
            if await ramp(graph.pen, to: 0, over: SoundFeel.penFollower.releaseSeconds) { graph.pen.stop() }
        }
    }

    /// 笔按着不动时，手势识别器不再报事件，音量会停在最后那个速度上——按着不动也一直沙沙响。
    /// 所以笔落着的时候每一步（`rampStepSeconds`）看一眼：这么久没新事件，就当笔在原地，喂给跟随器一个「没动」。
    private func watchForStillPen() {
        penStillWatch?.cancel()
        let step = SoundFeel.Mix.rampStepSeconds
        penStillWatch = Task {
            while true {
                do { try await Task.sleep(for: .seconds(step)) } catch { return }
                guard let last = lastPen else { return }
                let now = ContinuousClock.now
                guard (now - last.time).inSeconds >= step else { continue }
                lastPen = (last.point, now)
                setPenVolume(follower.gain(after: .moved(last.point, now)))
            }
        }
    }

    // MARK: 工具
    /// 在 ±amount 之间均匀取一个随机数（`unitInterval() * 2 − 1` 把 0…1 映射到 −1…1）。
    private func jitter(_ amount: Double) -> Double {
        (random.unitInterval() * 2 - 1) * amount
    }

    /// 把一个节点的音量线性渐变到 `target`，每 `rampStepSeconds` 走一步。被取消时返回 false。
    private func ramp(_ node: AVAudioPlayerNode, to target: Float, over seconds: Double) async -> Bool {
        let step = SoundFeel.Mix.rampStepSeconds
        let steps = max(1, Int((seconds / step).rounded(.up)))
        let from = node.volume
        for index in 1 ... steps {
            do { try await Task.sleep(for: .seconds(step)) } catch { return false }
            node.volume = from + (target - from) * Float(index) / Float(steps)
        }
        return true
    }

    /// 系统事件：打断、引擎配置变化（插拔耳机、换蓝牙）、媒体服务重置、别的 App 开始/停止放声音。
    private func observeSystem() {
        let center = NotificationCenter.default
        observers = [
            Task { [weak self] in
                for await note in center.notifications(named: AVAudioSession.interruptionNotification) {
                    guard let self else { return }
                    let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                    switch raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) {
                    case .began?:
                        isInterrupted = true
                        cancelFades()
                    case .ended?:
                        isInterrupted = false
                        restartAfterSystemStop()
                    default:
                        break
                    }
                }
            },
            Task { [weak self] in
                for await note in center.notifications(named: .AVAudioEngineConfigurationChange) {
                    guard let self else { return }
                    guard let engine = note.object as? AVAudioEngine, engine === graph?.engine else { continue }
                    restartAfterSystemStop()
                }
            },
            Task { [weak self] in
                for await _ in center.notifications(named: AVAudioSession.mediaServicesWereResetNotification) {
                    guard let self else { return }
                    // 旧引擎和节点都作废了：换一份新的混音图（素材缓冲区不依赖引擎，接着用）。
                    cancelFades()
                    graph = Graph()
                    activateSession()
                    resume()
                }
            },
            Task { [weak self] in
                for await note in center.notifications(named: AVAudioSession.silenceSecondaryAudioHintNotification) {
                    guard let self else { return }
                    let raw = note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt
                    switch raw.flatMap(AVAudioSession.SilenceSecondaryAudioHintType.init(rawValue:)) {
                    case .begin?: othersArePlaying = true
                    case .end?: othersArePlaying = false
                    default: break
                    }
                    updateAmbient()
                }
            },
        ]
    }

    private func log(_ what: String, _ error: Error) {
        #if DEBUG
        print("[声音] \(what)：\(error)")
        #endif
    }
}
