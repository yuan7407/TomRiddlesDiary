// store-durable.ts — Workers 用的 Store：一个全局 Durable Object（SQLite 存储）
//
// 所属：server/ Workers 专用（import "cloudflare:workers"），Node 侧不编译它。
// 为什么用 Durable Object：Workers 本身无状态、同时有很多实例；challenge 一次性与计数需要强一致。
// 一个全局 DO 实例（idFromName("global")）里的操作天然串行，适合第一期的小流量；量大了再分片。
// 为什么用 SQLite 后端：Cloudflare 文档写明免费档只提供 SQLite 存储的 Durable Object。
// 每个 RPC 方法内部只有同步 SQL、没有 await，所以「检查 + 修改」在 DO 里是原子的。
// 与 MemoryStore 语义一致：challenge 一次性且过期作废；saveKey 不覆盖；counter 只增；日计数只留当天。

import { DurableObject } from "cloudflare:workers";
import type { DailyTurn, KeyRecord, Store } from "./store.js";
import type { AttestEnvironment } from "./settings.js";

export class BackendState extends DurableObject<unknown> {
  private readonly sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: unknown) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`CREATE TABLE IF NOT EXISTS challenges (value TEXT PRIMARY KEY, expires_at INTEGER NOT NULL)`);
    this.sql.exec(
      `CREATE TABLE IF NOT EXISTS keys (key_id TEXT PRIMARY KEY, public_key TEXT NOT NULL, counter INTEGER NOT NULL, env TEXT NOT NULL, created_at INTEGER NOT NULL)`,
    );
    this.sql.exec(`CREATE TABLE IF NOT EXISTS daily (bucket TEXT NOT NULL, day TEXT NOT NULL, used INTEGER NOT NULL, PRIMARY KEY (bucket, day))`);
  }

  async issueChallenge(challenge: string, now: number, ttlMs: number, maxOutstanding: number): Promise<boolean> {
    this.sql.exec(`DELETE FROM challenges WHERE expires_at <= ?`, now);
    const count = this.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM challenges`).one().n;
    if (count >= maxOutstanding) return false;
    this.sql.exec(`INSERT OR REPLACE INTO challenges (value, expires_at) VALUES (?, ?)`, challenge, now + ttlMs);
    return true;
  }

  async consumeChallenge(challenge: string, now: number): Promise<boolean> {
    const rows = this.sql.exec<{ expires_at: number }>(`SELECT expires_at FROM challenges WHERE value = ?`, challenge).toArray();
    if (rows.length === 0) return false;
    this.sql.exec(`DELETE FROM challenges WHERE value = ?`, challenge);
    return rows[0]!.expires_at > now;
  }

  async getKey(keyId: string): Promise<KeyRecord | null> {
    const rows = this.sql
      .exec<{ public_key: string; counter: number; env: string; created_at: number }>(
        `SELECT public_key, counter, env, created_at FROM keys WHERE key_id = ?`,
        keyId,
      )
      .toArray();
    const row = rows[0];
    if (!row) return null;
    return { publicKey: row.public_key, counter: row.counter, env: row.env as AttestEnvironment, createdAt: row.created_at };
  }

  async saveKey(keyId: string, record: KeyRecord): Promise<void> {
    this.sql.exec(
      `INSERT OR IGNORE INTO keys (key_id, public_key, counter, env, created_at) VALUES (?, ?, ?, ?, ?)`,
      keyId,
      record.publicKey,
      record.counter,
      record.env,
      record.createdAt,
    );
  }

  async advanceCounter(keyId: string, counter: number): Promise<boolean> {
    const rows = this.sql.exec<{ counter: number }>(`SELECT counter FROM keys WHERE key_id = ?`, keyId).toArray();
    const row = rows[0];
    if (!row || counter <= row.counter) return false;
    this.sql.exec(`UPDATE keys SET counter = ? WHERE key_id = ?`, counter, keyId);
    return true;
  }

  async takeDailyTurn(bucket: string, day: string, limit: number): Promise<DailyTurn> {
    this.sql.exec(`DELETE FROM daily WHERE day <> ?`, day);
    const rows = this.sql.exec<{ used: number }>(`SELECT used FROM daily WHERE bucket = ? AND day = ?`, bucket, day).toArray();
    const used = rows[0]?.used ?? 0;
    if (used >= limit) return { allowed: false, used };
    this.sql.exec(
      `INSERT INTO daily (bucket, day, used) VALUES (?, ?, 1) ON CONFLICT (bucket, day) DO UPDATE SET used = used + 1`,
      bucket,
      day,
    );
    return { allowed: true, used: used + 1 };
  }
}

/** Worker 侧的 Store 适配器：每个方法转成对全局 DO 的一次 RPC 调用。 */
export class DurableStoreClient implements Store {
  constructor(private readonly stub: DurableObjectStub<BackendState>) {}

  issueChallenge(challenge: string, now: number, ttlMs: number, maxOutstanding: number): Promise<boolean> {
    return this.stub.issueChallenge(challenge, now, ttlMs, maxOutstanding);
  }
  consumeChallenge(challenge: string, now: number): Promise<boolean> {
    return this.stub.consumeChallenge(challenge, now);
  }
  async getKey(keyId: string): Promise<KeyRecord | null> {
    return (await this.stub.getKey(keyId)) as KeyRecord | null;
  }
  saveKey(keyId: string, record: KeyRecord): Promise<void> {
    return this.stub.saveKey(keyId, record);
  }
  advanceCounter(keyId: string, counter: number): Promise<boolean> {
    return this.stub.advanceCounter(keyId, counter);
  }
  async takeDailyTurn(bucket: string, day: string, limit: number): Promise<DailyTurn> {
    return (await this.stub.takeDailyTurn(bucket, day, limit)) as DailyTurn;
  }
}
