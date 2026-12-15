// store.ts — 服务端状态存储的接口
//
// 所属：server/ 核心。只定义接口与数据形状，三种实现分别在
// store-memory.ts（测试）、store-file.ts（上海 Node）、store-durable.ts（Workers Durable Object）。
// 为什么只有这些方法：服务端按「最少数据」只存四样东西——未用的 challenge、
// 已 attest 的公钥与 counter、每设备每天的计数、放行模式的全局日计数。
// 不存任何请求体、图片、模型回应，也不存 attestation receipt（第一期不做欺诈评估）。
// 每个方法都是「检查 + 修改」一步完成，调用方不需要也不应该自己先读再写，
// 这样 Durable Object 与 Node 单线程下都不会出现两个请求交错导致 challenge 被用两次。

import type { AttestEnvironment } from "./settings.js";

/** 一个已通过 attestation 的 App Attest 公钥。 */
export interface KeyRecord {
  /** 未压缩 P-256 公钥（65 字节：0x04 ‖ X ‖ Y），Base64。 */
  readonly publicKey: string;
  /** 最近一次被接受的 assertion counter。新 assertion 的 counter 必须严格大于它。 */
  readonly counter: number;
  readonly env: AttestEnvironment;
  /** 首次 attest 的时间（毫秒时间戳）。 */
  readonly createdAt: number;
}

/** takeDailyTurn 的结果：allowed=false 时 used 是当前已用次数（不再增加）。 */
export interface DailyTurn {
  readonly allowed: boolean;
  readonly used: number;
}

export interface Store {
  /**
   * 登记一个新 challenge，过期时间 = now + ttlMs。
   * 返回 false 表示未过期的 challenge 已到 maxOutstanding 上限（调用方回 503 busy）。
   */
  issueChallenge(challenge: string, now: number, ttlMs: number, maxOutstanding: number): Promise<boolean>;
  /** 消费一个 challenge：存在且未过期才返回 true，并且同时删除（一次性）。 */
  consumeChallenge(challenge: string, now: number): Promise<boolean>;
  getKey(keyId: string): Promise<KeyRecord | null>;
  /** 只在该 keyId 还没有记录时保存；已有记录时保留旧的（不把 counter 重置回 0）。 */
  saveKey(keyId: string, record: KeyRecord): Promise<void>;
  /** counter 严格大于已存值才更新并返回 true；key 不存在或 counter 不增返回 false。 */
  advanceCounter(keyId: string, counter: number): Promise<boolean>;
  /**
   * 给 bucket 在 day（UTC 日期 YYYY-MM-DD）这天记一次。
   * 已用次数 < limit 才记并返回 allowed=true；否则不记、返回 allowed=false。
   * 实现可以丢掉 day 之前的旧计数（只需要当天的）。
   */
  takeDailyTurn(bucket: string, day: string, limit: number): Promise<DailyTurn>;
}
