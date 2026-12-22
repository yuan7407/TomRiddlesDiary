// settings.ts — 服务端所有可调参数的唯一定义处
//
// 所属：server/ 核心（Workers 与 Node 共用），纯数据，不依赖任何运行时 API。
// 为什么集中在这里：AGENTS.md 规定经验性常量只许有一处定义、带单位与出处；
// 部署相关的值（key、盐、Team ID、放行截止时间、端口、状态文件）走环境变量，
// 不在这里——这里只放「改了要重新发版」的行为参数。
// 限流类数值全部「未经测量」：第一期没有任何真实使用数据，推算依据写在每项旁边，
// 上线后看日志里的 429 次数再调。

/** 服务端行为参数。所有字段只读；测试可以整体复制后覆盖个别值。 */
export interface Settings {
  /** 每台设备每个 UTC 自然日最多转发几次（次/设备/UTC 日）。 */
  readonly dailyRequestsPerDevice: number;
  /** 临时放行模式下，所有设备合计每个 UTC 日最多转发几次（次/UTC 日）。 */
  readonly bypassDailyTotal: number;
  /** 放行截止时间离这一版构建最多允许多少天（天）。超过就当配置错误、按关闭处理（判定见 config.ts）。 */
  readonly bypassMaxDays: number;
  /** 一次性 challenge 的有效期（秒）。 */
  readonly challengeTtlSeconds: number;
  /** 同时存在的未用 challenge 上限（个）。到上限 /v1/challenge 回 503 busy。 */
  readonly maxOutstandingChallenges: number;
  /** 请求体最大字节数（字节）。超过回 413 too_large。 */
  readonly maxBodyBytes: number;
  /** 转发给上游的 max_tokens 上限（token）。客户端给的值取 min。 */
  readonly maxTokensCap: number;
  /** temperature 允许范围 [下限, 上限]（无单位）。客户端给的值夹进这个范围。 */
  readonly temperatureRange: readonly [number, number];
  /** 等上游回应的最长时间（毫秒）。超时回 504 upstream_timeout。 */
  readonly upstreamTimeoutMs: number;
  /** App 的 bundle ID，App Attest 校验 App ID = TeamID.bundleID 时用。 */
  readonly appleBundleId: string;
  /** 接受哪些 App Attest 环境（aaguid 对应的环境名）。 */
  readonly acceptedAttestEnvironments: readonly AttestEnvironment[];
  /** Node 入口默认监听端口（TCP 端口号）。环境变量 PORT 可覆盖。 */
  readonly nodeDefaultPort: number;
  /** Node 收到 SIGTERM 后最多等未完成连接多久就落盘退出（毫秒）。 */
  readonly nodeShutdownGraceMs: number;
}

/** 一家能用的上游（Chat Completions 形状）。 */
export interface Upstream {
  /** 完整 URL。 */
  readonly chatUrl: string;
  /** 模型名。客户端发来的 model 一律丢弃，只用这个。 */
  readonly model: string;
  /** 这家的 key 放在哪个 secret 里。每家一个名字：切过去时不会拿错另一家的 key。 */
  readonly keyName: string;
}

/**
 * 能切换的上游。部署变量 `UPSTREAM` 选一个，空 = `deepseek`。
 *
 * 为什么是写死的几家而不是「填任意网址」：日记内容发给谁，同意书和隐私政策里写的是具体公司名；
 * 能随手填网址，就能在没改文案的情况下把日记发到别处。换一家要同步改的文案清单见 server/README.md「换上游」。
 *
 * 请求体三家通用：都收 `image_url` 里的 data:image/png;base64，都认 `thinking: {type:"disabled"}`。
 * - deepseek：2026-11-17 用真实请求确认过。
 * - tencent-sg / tencent-us（腾讯云国际站 TokenHub，2026-12-22 加）：**只对过文档，没发过真实请求**。
 *   地址与 key 按地域独立（https://www.tencentcloud.com/document/product/1300/78941），图片格式见 /1300/82345，关思考见 /1300/80637。
 *   模型选腾讯自己的 hy4-flash：能读图，不涉及第三方模型厂商。人设是照 DeepSeek 调的，切过去前要重跑真模型实测。
 */
export const UPSTREAMS = Object.freeze({
  deepseek: {
    chatUrl: "https://api.deepseek.com/v1/chat/completions",
    // 与 App Debug 配置的 ORACLE_MODEL 相同。官方已把 V4 Flash 换成 V4.1 Flash，旧名仍被接受、由新模型回答
    // （https://api-docs.deepseek.com/quick_start/pricing，2026-12-22 核对），建议的新名是 deepseek-flash。
    // 新名还没发过真实请求，等新 key 生效、重跑真模型实测时和 ORACLE_MODEL 一起换。
    model: "deepseek-v4-flash",
    keyName: "DEEPSEEK_API_KEY",
  },
  "tencent-sg": {
    chatUrl: "https://tokenhub-intl.tencentcloudmaas.com/v1/chat/completions",
    model: "hy4-flash",
    keyName: "TOKENHUB_API_KEY",
  },
  "tencent-us": {
    chatUrl: "https://tokenhub-us.tencentcloudmaas.com/v1/chat/completions",
    model: "hy4-flash",
    keyName: "TOKENHUB_API_KEY",
  },
} as const satisfies Record<string, Upstream>);

export type UpstreamName = keyof typeof UPSTREAMS;

/** App Attest 的两种环境，由 authenticatorData 的 aaguid 决定。 */
export type AttestEnvironment = "production" | "development";

export const SETTINGS: Settings = Object.freeze({
  // 未经测量。推算：一天写 30 轮 × 每轮最多 2 次请求（身份/语言重试）= 60，
  // 再留 20 次给记忆压缩等后台请求，取 80。没有真实使用数据，上线后按 429 次数调。
  dailyRequestsPerDevice: 80,
  // 未经测量。只给 TestFlight 内部测试的几个人用：按 3–4 人 × 80 次估的上限。
  // 它也是「放行开着时被人盗用」的最坏日损失上限。
  bypassDailyTotal: 300,
  // 防止「开了忘关」：正常用法是开 7 天，留一倍余量取 14 天。不是测量值，是安全护栏。
  bypassMaxDays: 14,
  // 未经测量。客户端拿到 challenge 后立刻用（attest 或 chat），正常在几秒内；
  // 5 分钟足够覆盖慢网与 App Attest 首次联系 Apple 的耗时。
  challengeTtlSeconds: 300,
  // 未经测量。防止有人狂刷 /v1/challenge 把内存撑爆的上限；
  // 单个 challenge 约 100 字节，1 万个约 1 MB，对 256 MB 的进程限额无压力。
  maxOutstandingChallenges: 10000,
  // 4 MiB。未经测量：一轮笔迹 PNG 按 base64 计（约原始体积的 4/3），
  // 加上 system prompt 与上下文文字。客户端编码步骤会量一次真实快照体积并在客户端注释里写明。
  maxBodyBytes: 4 * 1024 * 1024,
  // 与客户端 InteractionSettings.oracleRequest.maxTokens 一致（300）。
  maxTokensCap: 300,
  // 未经测量。规划时定的护栏：客户端现用 0.85，留足调 persona 的余地，
  // 同时不让被改过的客户端把温度拉到很高去浪费额度。
  temperatureRange: Object.freeze([0, 1.5]) as readonly [number, number],
  // 必须小于客户端单次请求超时 20 秒（InteractionSettings.oracleRequest.timeout），
  // 这样客户端收到的是我们明确的 504，而不是自己超时的「连不上」。留 2 秒给网络往返。
  upstreamTimeoutMs: 18000,
  // 用户决定的正式 bundle ID（另一个运行在 App 侧改）。
  appleBundleId: "com.yuan7407.tomriddlesdiary",
  // Apple 文档：分发到 TestFlight / App Store 后忽略 entitlement、一律用 production。
  // 只接受 production 意味着 Xcode 直接装的 Debug 包（development）过不了——Debug 本来就直连 DeepSeek。
  acceptedAttestEnvironments: Object.freeze(["production"]) as readonly AttestEnvironment[],
  // 上海服务器上只绑 127.0.0.1:8787；部署前已核对 8787 空闲。
  nodeDefaultPort: 8787,
  // 未经测量。正常请求最长约为上游超时 18 秒；但停服务时不必等它们，5 秒内没断的连接直接放弃。
  // systemd 默认 90 秒才强杀，这个值只要明显小于它即可。
  nodeShutdownGraceMs: 5000,
});
