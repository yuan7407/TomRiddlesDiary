// store-memory.ts — 内存里的 Store 实现
//
// 所属：server/ 核心（不依赖 Node 或 Workers 专有 API）。
// 用途：单元测试直接用；上海的 FileStore 继承它，在每次改动后把需要持久化的部分写盘。
// 为什么 challenge 只放内存：TTL 只有几分钟，进程重启后作废是对的（客户端会重取一次）。
// 日计数只保留当天：换日时整表清空，内存不会随时间增长。

import type { DailyTurn, KeyRecord, Store } from "./store.js";

/** FileStore 需要持久化的那部分状态。 */
export interface PersistentState {
  keys: Record<string, KeyRecord>;
  daily: { day: string | null; counts: Record<string, number> };
}

export class MemoryStore implements Store {
  protected readonly challenges = new Map<string, number>();
  protected readonly keys = new Map<string, KeyRecord>();
  protected dailyDay: string | null = null;
  protected readonly dailyCounts = new Map<string, number>();

  async issueChallenge(challenge: string, now: number, ttlMs: number, maxOutstanding: number): Promise<boolean> {
    // 先清掉过期的，再看是否到上限：到上限的判断只算「还能被用的」。
    for (const [value, expiresAt] of this.challenges) {
      if (expiresAt <= now) this.challenges.delete(value);
    }
    if (this.challenges.size >= maxOutstanding) return false;
    this.challenges.set(challenge, now + ttlMs);
    return true;
  }

  async consumeChallenge(challenge: string, now: number): Promise<boolean> {
    const expiresAt = this.challenges.get(challenge);
    if (expiresAt === undefined) return false;
    // 不论是否过期都删掉：过期的也不该再留着。
    this.challenges.delete(challenge);
    return expiresAt > now;
  }

  async getKey(keyId: string): Promise<KeyRecord | null> {
    return this.keys.get(keyId) ?? null;
  }

  async saveKey(keyId: string, record: KeyRecord): Promise<void> {
    if (this.keys.has(keyId)) return;
    this.keys.set(keyId, record);
    this.changed();
  }

  async advanceCounter(keyId: string, counter: number): Promise<boolean> {
    const record = this.keys.get(keyId);
    if (!record || counter <= record.counter) return false;
    this.keys.set(keyId, { ...record, counter });
    this.changed();
    return true;
  }

  async takeDailyTurn(bucket: string, day: string, limit: number): Promise<DailyTurn> {
    if (this.dailyDay !== day) {
      this.dailyDay = day;
      this.dailyCounts.clear();
    }
    const used = this.dailyCounts.get(bucket) ?? 0;
    if (used >= limit) return { allowed: false, used };
    this.dailyCounts.set(bucket, used + 1);
    this.changed();
    return { allowed: true, used: used + 1 };
  }

  /** 导出需要持久化的状态（不含 challenge）。 */
  protected snapshot(): PersistentState {
    return {
      keys: Object.fromEntries(this.keys),
      daily: { day: this.dailyDay, counts: Object.fromEntries(this.dailyCounts) },
    };
  }

  /** 从持久化状态恢复。 */
  protected restore(state: PersistentState): void {
    this.keys.clear();
    for (const [id, record] of Object.entries(state.keys)) this.keys.set(id, record);
    this.dailyDay = state.daily.day;
    this.dailyCounts.clear();
    for (const [bucket, n] of Object.entries(state.daily.counts)) this.dailyCounts.set(bucket, n);
  }

  /** 持久化状态变了。内存实现什么也不做；FileStore 覆盖它去写盘。 */
  protected changed(): void {}
}
