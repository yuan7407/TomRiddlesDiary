// config.ts — 读部署环境变量，校验必填项，算出临时放行开关的状态
//
// 所属：server/ 核心（Workers 与 Node 共用）。输入是一个「名字 → 字符串」的环境表，
// 输出是不可变的 Config；不读文件、不碰网络。
// 为什么这样做：
// - 缺必填项（所选上游的 key、LOG_HASH_SALT）就抛错，让进程起不来——宁可明确失败，
//   也不带着空 key 去调上游。错误信息只写缺了哪个名字，绝不带任何值。
// - 放行开关的「截止时间离这一版构建超过 bypassMaxDays 天就当配置错误」按**构建时间**判定
//   （scripts/embed-privacy.mjs 写进 src/generated/build-info.ts，由入口传进来）。
//   早先按加载那一刻的「现在」判定，但 Node 每次重启、Workers 每次换 isolate 都会重新加载：
//   一个写成 60 天后的截止时间，部署时被判为关，第 46 天后某次重启就会变成开着——护栏本为防「开了忘关」，
//   结果却让写错的配置日后自动开启。构建时间在产物里固定，所以「过远 = 这一版永远关」。
//   代价：要把放行延到构建后 14 天以外，必须重新构建部署（Workers 改 --var 本来就要重新部署；
//   上海改环境文件后，若离构建已超过 14 天，也要重新构建、重传 dist）。这是安全的方向。
//   请求时只再看「现在是否早于截止时间」，过了时间自动关。

import { SETTINGS, UPSTREAMS, type Settings, type Upstream, type UpstreamName } from "./settings.js";

/** 环境表：Node 的 process.env 与 Workers 的 env 都能传进来。 */
export type EnvTable = Readonly<Record<string, string | undefined>>;

/** 临时放行开关的状态。只有 armed 且当前时间早于 until 才算开着。 */
export type BypassState =
  | { readonly state: "off" }
  | { readonly state: "armed"; readonly until: number }
  | { readonly state: "rejected"; readonly why: "invalid" | "past" | "too_far" };

/** 加载后的配置。upstreamApiKey 与 logHashSalt 只给 forward/log 用，不得写进日志或响应。 */
export interface Config {
  readonly settings: Settings;
  /** 日记发给哪一家（`UPSTREAMS` 的名字）。会写进启动日志：发给谁必须查得到。 */
  readonly upstreamName: UpstreamName;
  readonly upstream: Upstream;
  readonly upstreamApiKey: string;
  readonly logHashSalt: string;
  /** null = 待填（App Attest 未配置，/v1/attest 回 503）。 */
  readonly appleTeamId: string | null;
  readonly bypass: BypassState;
}

/** 配置错误。message 只含变量名与规则，不含任何值。 */
export class ConfigError extends Error {
  override name = "ConfigError";
}

// Apple Team ID 是 10 位大写字母或数字（Apple 样例为 "1234567890"）。
const TEAM_ID_PATTERN = /^[A-Z0-9]{10}$/;
// 只接受明确带 UTC 标记的 ISO 8601 时间，例如 2026-12-22T00:00:00Z；
// 不接受不带时区的写法，避免「按哪个时区算」的歧义。
const ISO_UTC_PATTERN = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d{1,3})?)?Z$/;
const DAY_MS = 24 * 60 * 60 * 1000;

function trimmed(env: EnvTable, name: string): string {
  return (env[name] ?? "").trim();
}

/**
 * 从环境表加载配置。
 * - `now`：毫秒时间戳，用来判定放行截止时间是否已过。
 * - `builtAt`：这一版的构建时间（毫秒时间戳，入口传 `BUILT_AT_MS`），用来判定截止时间是否过远。
 *   取 `now` 与它较早的那个当起点：时钟偏差让构建时间晚于现在时，也不会放宽护栏。
 * - 失败边界：UPSTREAM 不认得、缺所选上游的 key / LOG_HASH_SALT、APPLE_TEAM_ID 格式不对 → 抛 ConfigError。
 *   UPSTREAM 写错不退回默认那家：那等于把日记发给了一个部署的人没选的公司。
 *   放行开关写错不抛错，而是按关闭处理（rejected），由启动日志说清楚——写错开关的安全方向是「关」。
 */
export function loadConfig(env: EnvTable, now: number, builtAt: number, settings: Settings = SETTINGS): Config {
  const upstreamName = trimmed(env, "UPSTREAM") || "deepseek";
  if (!isUpstreamName(upstreamName)) throw new ConfigError(`UPSTREAM 只能是 ${Object.keys(UPSTREAMS).join(" / ")}（留空 = deepseek）`);
  const upstream: Upstream = UPSTREAMS[upstreamName];
  const upstreamApiKey = trimmed(env, upstream.keyName);
  if (!upstreamApiKey) throw new ConfigError(`缺少必填的环境变量 ${upstream.keyName}`);
  const logHashSalt = trimmed(env, "LOG_HASH_SALT");
  if (!logHashSalt) throw new ConfigError("缺少必填的环境变量 LOG_HASH_SALT");

  const teamRaw = trimmed(env, "APPLE_TEAM_ID");
  if (teamRaw && !TEAM_ID_PATTERN.test(teamRaw)) {
    throw new ConfigError("APPLE_TEAM_ID 必须是 10 位大写字母或数字（留空表示待填）");
  }

  return Object.freeze({
    settings,
    upstreamName,
    upstream,
    upstreamApiKey,
    logHashSalt,
    appleTeamId: teamRaw || null,
    bypass: parseBypass(trimmed(env, "ATTEST_BYPASS_UNTIL"), now, Math.min(now, builtAt), settings.bypassMaxDays),
  });
}

function isUpstreamName(name: string): name is UpstreamName {
  return Object.hasOwn(UPSTREAMS, name);
}

function parseBypass(raw: string, now: number, since: number, maxDays: number): BypassState {
  if (!raw) return { state: "off" };
  if (!ISO_UTC_PATTERN.test(raw)) return { state: "rejected", why: "invalid" };
  const until = Date.parse(raw);
  if (Number.isNaN(until)) return { state: "rejected", why: "invalid" };
  if (until <= now) return { state: "rejected", why: "past" };
  if (until - since > maxDays * DAY_MS) return { state: "rejected", why: "too_far" };
  return { state: "armed", until };
}

/** 此刻临时放行是否开着。 */
export function bypassActive(config: Config, now: number): boolean {
  return config.bypass.state === "armed" && now < config.bypass.until;
}

/**
 * 启动日志里那一行的中文说明：attest 状态，以及日记转发给哪一家。只写状态、截止时间与上游名，不写 key、盐、Team ID。
 */
export function describeAttestStatus(config: Config): string {
  const team = config.appleTeamId ? "App Attest 已配置 Team ID" : "App Attest 未配置：Team ID 待填";
  let bypass: string;
  switch (config.bypass.state) {
    case "off":
      bypass = "临时放行：关闭";
      break;
    case "armed":
      bypass = `临时放行：开着，到 ${new Date(config.bypass.until).toISOString()} 自动关闭（放行的请求标 bypassed，不算已校验）`;
      break;
    case "rejected": {
      const why = {
        invalid: "格式不对（要 ISO 8601 UTC，如 2026-12-22T00:00:00Z）",
        past: "截止时间已过",
        too_far: `截止时间离这一版构建超过 ${config.settings.bypassMaxDays} 天，当作配置错误（要延长须重新构建部署）`,
      }[config.bypass.why];
      bypass = `临时放行：按关闭处理——ATTEST_BYPASS_UNTIL ${why}`;
      break;
    }
  }
  return `${team}；${bypass}；上游：${config.upstreamName}（${config.upstream.model}）`;
}
