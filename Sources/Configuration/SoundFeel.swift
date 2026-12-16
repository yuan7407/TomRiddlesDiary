//
//  SoundFeel.swift
//  模块：Configuration（集中配置。本文件只用 Foundation）
//
//  文件职责：声音的全部经验性常数——每个音效的配方、背景循环、写字声、笔速跟随，
//  以及播放时的混音（各路音量、淡入淡出、每次播放的随机偏移、同时几个声部）。
//  合成在 `Sources/Sound`（纯逻辑，不读这里），播放在 `Sources/Features/Audio`；两边的数都只从这里取。
//
//  ── 这些数是哪来的（必须先读）──
//  **全部未经真机验证。** 它们是 2026-11 按「听得见但不抢、像纸和旧书、不像游戏音效」定的设计取值，
//  音高、频带、时长按真实声音的量级估：纸页翻动的能量大致在 1–5 kHz、书合上的闷响在 50–100 Hz、
//  笔尖擦纸在 2–5 kHz；没有在 iPhone Duo 上听过，也没有和任何录音比对过。
//  打算怎么验：Duo 真机上戴耳机和外放各听一遍，按「听得见但不想关」调——
//  · 混音：先调背景乐到「安静的房间里刚好听得见」，再让翻页、合本子、写字声以它为参照；
//  · 写字声：自己写一段、看他写一段，问「像不像钢笔在纸上」，再调频带和颗粒；
//  · 笔速跟随：用 A10 的量尺量出真人写字速度分布后，再复核「多慢算没声」。
//
//  单位约定与仓库一致（决策 25）：长度写成「字高」的倍数，时间用绝对秒，频率 Hz，音量 dB。
//
import Foundation

nonisolated enum SoundFeel {
    // MARK: 总体

    /// 合成用的采样率（Hz）。44 100 是 iOS 设备硬件的常见采样率；硬件不同时由系统混音器转换。
    static let sampleRate: Double = 44_100

    /// 没设置过时声音是否开着。用户要求「加入音效」，所以默认开；手机静音键照样能让它全部静音。
    static let enabledByDefault = true

    /// 所有一次性音效首尾的淡入淡出（秒）。5 毫秒是消掉端点咔哒的常用最短值，短到听不出是淡入。
    /// 写字声的端点淡入淡出也用它（见 `penScratch`），同一件事只有一个数。
    static let edgeFadeSeconds: Double = 0.005

    /// 一次性音效渲染后的峰值（dBFS）。留 3 dB 余量给播放时的随机增益和几个声部叠加。
    static let oneShotPeakDb: Double = -3

    // MARK: 一次性音效

    /// 每个音效的配方。时间是秒（从这个音效开始算），频率 Hz，层增益 dB（相对这一层归一后的峰值）。
    static func recipe(for cue: SoundCue) -> SoundRecipe {
        switch cue {
        case .bookOpen: bookOpen
        case .bookClose: bookClose
        case .pageTurn: pageTurn
        case .pensieveOpen: pensieveOpen
        case .pensieveClose: pensieveClose
        case .vignette: vignette
        }
    }

    /// 翻页：纸面扫过的「哗」（中心从 1.8 kHz 扫到 4.2 kHz、带纸张颤动），末尾纸落定的一下轻响。
    static let pageTurn = SoundRecipe(
        layers: [
            .noiseBand(.init(
                offsetSeconds: 0, durationSeconds: 0.5, attackSeconds: 0.06, releaseSeconds: 0.25,
                startHz: 1800, endHz: 4200, q: 0.8,
                flutterHz: 22, flutterDepth: 0.5,
                gainDb: 0
            )),
            .thump(.init(
                offsetSeconds: 0.42, startHz: 140, endHz: 140, decaySeconds: 0.08,
                noiseLowpassHz: 400, noiseMix: 0.5, gainDb: -10
            )),
        ],
        peakDb: oneShotPeakDb,
        edgeFadeSeconds: edgeFadeSeconds
    )

    /// 打开本子：皮面书脊一声短短的吱呀（窄带、颤得厉害），翻开时带起的一阵风，封面摊平的一下闷响。
    /// 外屏滑开时这一声在封面**开始**自己转完剩下那段时起（`BookCoverView.onOpenMotionStarted`），
    /// 所以闷响直接排在 `CoverLook.Motion.finishOpenDuration` 秒：和封面落定、那声重触感是同一刻，同一件事只有一个数。
    /// 掀开手机（`CoverState.opensBook`）没有封面动画，吱呀和风声就是掀开的那一下，闷响在它之后。
    static let bookOpen = SoundRecipe(
        layers: [
            .noiseBand(.init(
                offsetSeconds: 0, durationSeconds: 0.35, attackSeconds: 0.03, releaseSeconds: 0.12,
                startHz: 600, endHz: 900, q: 4,
                flutterHz: 35, flutterDepth: 0.8,
                gainDb: -8
            )),
            .noiseBand(.init(
                offsetSeconds: 0.1, durationSeconds: 0.5, attackSeconds: 0.15, releaseSeconds: 0.3,
                startHz: 400, endHz: 1600, q: 0.7,
                gainDb: -10
            )),
            .thump(.init(
                offsetSeconds: CoverLook.Motion.finishOpenDuration, startHz: 90, endHz: 60, decaySeconds: 0.22,
                noiseLowpassHz: 250, noiseMix: 0.3, gainDb: 0
            )),
        ],
        peakDb: oneShotPeakDb,
        edgeFadeSeconds: edgeFadeSeconds
    )

    /// 合上本子：合拢前挤出的一小口气，然后是沉沉的一下。
    /// 这一声在合回来的动画**开始**时起（`BookCoverView.onCloseMotionStarted`），闷响排在 `CoverLook.Motion.closeDuration` 秒，
    /// 和封面落定、那声重触感同一刻；那口气提前 `bookClosePuffLeadSeconds` 秒出来。开头那段是静音（封面在落、还没合拢）。
    static let bookClose = SoundRecipe(
        layers: [
            .noiseBand(.init(
                offsetSeconds: CoverLook.Motion.closeDuration - bookClosePuffLeadSeconds, durationSeconds: 0.2, attackSeconds: 0.08, releaseSeconds: 0.1,
                startHz: 300, endHz: 800, q: 0.7,
                gainDb: -12
            )),
            .thump(.init(
                offsetSeconds: CoverLook.Motion.closeDuration, startHz: 75, endHz: 48, decaySeconds: 0.3,
                noiseLowpassHz: 200, noiseMix: 0.4, gainDb: 0
            )),
        ],
        peakDb: oneShotPeakDb,
        edgeFadeSeconds: edgeFadeSeconds
    )

    /// 合上时那口气比闷响早多少（秒）。0.15 秒：封面最后那一小段（easeIn 末尾最快）挤出空气，紧接着合拢。
    /// 未经真机验证：听着像两件分开的事就缩短，听不出那口气就加长。
    static let bookClosePuffLeadSeconds: Double = 0.15
    /// 冥想盆打开：一股往上旋的水声（300 Hz → 2.4 kHz，每秒打 6 个旋），中途浮起几点银光（E6、A6、D7）。
    /// 和吸入动画（`PensieveLook.openDuration` 0.9 秒）同时起：银光在吸到一小半时浮起，水声比动画多拖约 0.4 秒的尾巴，
    /// 银雾散满后才淡掉（2026-12-17 合入时对过，没有要对齐的落点，所以不引用时长）。
    static let pensieveOpen = SoundRecipe(
        layers: [
            .noiseBand(.init(
                offsetSeconds: 0, durationSeconds: 1.3, attackSeconds: 0.4, releaseSeconds: 0.5,
                startHz: 300, endHz: 2400, q: 2.5,
                swirlHz: 6, swirlDepthOctaves: 0.6,
                gainDb: -4
            )),
            .chime(.init(
                offsetSeconds: 0.35, partialsHz: [1318.5, 1760, 2349.3],
                noteSpacingSeconds: 0.12, decaySeconds: 0.8, gainDb: -16
            )),
        ],
        peakDb: oneShotPeakDb,
        edgeFadeSeconds: edgeFadeSeconds
    )

    /// 冥想盆合上：漩涡往下沉（2.4 kHz → 250 Hz），最后水面「噗」的一下。
    /// 「噗」落在纸吐回原处那一刻：引用 `PensieveLook.closeDuration`（0.7 秒），漩涡也在那时收完（2026-12-17 合入时对齐，原先是 0.95 / 1.0 秒）。
    static let pensieveClose = SoundRecipe(
        layers: [
            .noiseBand(.init(
                offsetSeconds: 0, durationSeconds: PensieveLook.closeDuration, attackSeconds: 0.2, releaseSeconds: 0.4,
                startHz: 2400, endHz: 250, q: 2.5,
                swirlHz: 6, swirlDepthOctaves: 0.6,
                gainDb: -4
            )),
            .thump(.init(
                offsetSeconds: PensieveLook.closeDuration, startHz: 220, endHz: 110, decaySeconds: 0.09,
                noiseLowpassHz: 600, noiseMix: 0.2, gainDb: -8
            )),
        ],
        peakDb: oneShotPeakDb,
        edgeFadeSeconds: edgeFadeSeconds
    )

    /// 小画浮现：四个音一串的细碎铃音（D6、G6、B6、D7，G 大调的分解和弦），外加一层很淡的高频闪光。
    static let vignette = SoundRecipe(
        layers: [
            .chime(.init(
                offsetSeconds: 0, partialsHz: [1174.7, 1568, 1975.5, 2349.3],
                noteSpacingSeconds: 0.09, decaySeconds: 0.9, gainDb: -6
            )),
            .noiseBand(.init(
                offsetSeconds: 0, durationSeconds: 0.8, attackSeconds: 0.05, releaseSeconds: 0.6,
                startHz: 6000, endHz: 6000, q: 3,
                flutterHz: 30, flutterDepth: 0.9,
                gainDb: -24
            )),
        ],
        peakDb: oneShotPeakDb,
        edgeFadeSeconds: edgeFadeSeconds
    )

    // MARK: 背景乐

    /// 「隐约的 BGM」：D 小调色彩的低音持续音（D2、A2、D3、F3），房间底噪，偶尔远处一声铃（D5、F5、A5、C6）。
    /// 持续音上面再叠两个高一些的分音（D4、A4）：手机外放大约 200–300 Hz 以下几乎放不出来，
    /// 只有 D2–F3 的话外放时持续音会整个消失、只剩每 32 秒三声铃。D4、A4 是同一个和弦往上的八度 / 五度，
    /// 戴耳机时只是让持续音亮一点，外放时它们就是听得见的那部分。外放下限是手机扬声器的一般量级，
    /// **Duo 的扬声器没有量过**：外放听不到持续音就把这两个往上抬，耳机里嫌亮就压低它们的 dB。
    /// 32 秒一循环：够长，听不出在重复；起伏周期取 32 秒的整数分之一，循环里正好走完整数次。
    /// 铃的分音比例 1 : 2.76 : 5.4 取自理想自由端金属棒的前几个振动模态（非谐和，所以听起来是「铃」不是「琴」）。
    static let ambient = AmbientLoopRecipe(
        loopSeconds: 32,
        partials: [
            .init(frequencyHz: 73.42, gainDb: 0, swellPeriodSeconds: 16),
            .init(frequencyHz: 110, gainDb: -4, swellPeriodSeconds: 10.67),
            .init(frequencyHz: 146.83, gainDb: -8, swellPeriodSeconds: 8),
            .init(frequencyHz: 174.61, gainDb: -12, swellPeriodSeconds: 32),
            .init(frequencyHz: 293.66, gainDb: -10, swellPeriodSeconds: 6.4),
            .init(frequencyHz: 440, gainDb: -14, swellPeriodSeconds: 5.33),
        ],
        detuneCents: 3,
        roomNoiseLowpassHz: 400,
        roomNoiseGainDb: -30,
        roomNoiseCrossfadeSeconds: 0.5,
        bells: .init(
            countPerLoop: 3,
            pitchesHz: [587.33, 698.46, 880, 1046.5],
            partialRatios: [1, 2.76, 5.4],
            decaySeconds: 4,
            gainDb: -18
        ),
        peakDb: -1
    )

    // MARK: 写字声

    /// 笔尖擦纸（你写字的循环素材和他回应的整条笔声共用）。
    static let penScratch = PenScratchConfiguration(
        // 1.5 秒 × 4 份：一笔很少超过 1.5 秒；4 份随机挑，连写几笔也不容易听出同一段。
        textureSeconds: 1.5,
        textureVariants: 4,
        // 3.2 kHz、Q 0.9：宽的一团高频「沙」；900 Hz 以下切掉，去掉风声感。
        bandHz: 3200,
        q: 0.9,
        highpassHz: 900,
        // 每秒 180 次、深 0.5 的起伏：纸纤维一根根擦过去的颗粒。
        grainRate: 180,
        grainDepth: 0.5,
        // 最轻的笔比最重的轻 10 dB：轻重听得出，但轻的不至于消失。
        pressureGainDb: -10 ... 0,
        // 每笔 ±150 音分、±2 dB 的随机：同一个字的每一笔听起来都略不同。
        pitchJitterCents: 150,
        gainJitterDb: 2,
        // 落笔「嗒」比满幅擦纸声低 14 dB、只有 3 毫秒：几乎听不出是单独的声音，只让起笔有个头。
        tapGainDb: -14,
        tapSeconds: 0.003,
        edgeFadeSeconds: edgeFadeSeconds,
        // −6 dBFS：留出随机增益（最多 +2 dB）的余量，保证不削波。
        peakDb: -6
    )

    /// 你写字时擦纸声跟着笔速走。
    static let penFollower = PenScratchFollowerConfiguration(
        // 每秒不到 0.3 个字高（9 毫米的字约每秒 2.7 毫米）算没在写：笔尖停着、手微微动不出声。
        silentBelow: 0.3,
        // 满音量就是手写的平均速度——直接引用手感配置，不另存一份。
        fullAt: HandwritingFeel.inkLengthPerSecondInReferenceScales,
        // 变大 20 毫秒（落笔立刻有声）、变小 80 毫秒（笔画转折处略慢下来时不会断成一截一截）。
        attackSeconds: 0.02,
        releaseSeconds: 0.08,
        pointsPerGlyphHeight: HandwritingFeel.referenceGlyphHeightInPoints
    )

    // MARK: 混音（播放层用）

    enum Mix {
        /// 各路的音量（dB，相对系统音量）。背景乐要压到「安静的房间里刚好听得见」，所以最低。
        static let effectsGainDb: Double = -12
        static let ambientGainDb: Double = -26
        static let replyScratchGainDb: Double = -14
        static let livePenGainDb: Double = -16

        /// 背景乐淡入（秒）：4 秒，慢到察觉不到它是什么时候开始的。
        static let ambientFadeInSeconds: Double = 4
        /// 背景乐淡出（秒）：被其他 App 的声音盖住或停掉时。
        static let ambientFadeOutSeconds: Double = 1.2
        /// 他的笔声被你打断时收掉的时长（秒）：够短，像笔被拿开；又不会咔哒。
        static let scratchStopFadeSeconds: Double = 0.05
        /// 音量渐变每一步多久（秒）：一帧（60 Hz 屏幕）一次。
        static let rampStepSeconds: Double = 1.0 / 60

        /// 一次性音效每次播放的随机音高（±音分）和增益（±dB）：同一声翻页每次略有不同，不像录好的一段在重放。
        static let oneShotPitchJitterCents: Double = 60
        static let oneShotGainJitterDb: Double = 1.5
        /// 他的笔声分段渲染，每段至少多长（秒）。整段回应一次渲染完再播，开头那几笔在渲染的时间里是哑的
        /// （Debug 构建里 15–20 秒的回应要算约 1 秒，估算值，没量过）；分段后第一段很快算好就开播，
        /// 后面每段在前一段播着的时候算。段的边界只落在两笔之间（`PenScratch.segmentEnds`），接缝处不会有缺口。
        /// 2 秒：远大于一段的渲染时间（Debug 约 0.1 秒），又短到开头几乎不等。未经真机验证：真机 Debug 开头仍哑就再缩短。
        static let replyRenderSegmentSeconds: Double = 2
        /// 一次性音效最多几个同时响（轮流使用的声部数）：连续翻几页时前一声不被掐断。
        static let effectVoices = 4
    }
}
