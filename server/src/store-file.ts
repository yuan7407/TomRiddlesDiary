// store-file.ts — 上海 Node 进程用的 Store：内存 + 每次改动后原子写一个 JSON 文件
//
// 所属：server/ Node 专用（用 node:fs），Workers 侧不 import 它。
// 为什么这样做：
// - 单进程、量很小（第一期只有内测几个人），一个 JSON 文件足够，不必引入数据库或第三方包。
// - 原子写：先写同目录的临时文件再 rename，进程在写一半时被杀也不会留下半个文件。
// - 文件权限 600：文件里有公钥和设备计数（不含日记内容），仍只该本服务用户能读。
// - 用同步 fs：Node 单线程下同步写天然串行，两个请求不会交错写坏文件；文件很小，阻塞时间可忽略。
// - 状态文件读不懂（被手改坏了）就抛错，进程起不来——不静默清空已 attest 的 key。

import { existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join, basename } from "node:path";
import { MemoryStore, type PersistentState } from "./store-memory.js";

const FILE_MODE = 0o600;

export class FileStore extends MemoryStore {
  private readonly path: string;

  /** 打开（或新建）状态文件。文件存在但内容不合法时抛错。 */
  constructor(path: string) {
    super();
    this.path = path;
    if (existsSync(path)) {
      const parsed = JSON.parse(readFileSync(path, "utf8")) as unknown;
      if (!isPersistentState(parsed)) throw new Error(`状态文件格式不对：${path}`);
      this.restore(parsed);
    }
  }

  /** 立即落盘（SIGTERM 时调用；平时每次改动都已落盘）。 */
  flush(): void {
    const tmp = join(dirname(this.path), `.${basename(this.path)}.${process.pid}.tmp`);
    writeFileSync(tmp, JSON.stringify(this.snapshot()), { mode: FILE_MODE });
    renameSync(tmp, this.path);
  }

  protected override changed(): void {
    this.flush();
  }
}

function isPersistentState(value: unknown): value is PersistentState {
  if (typeof value !== "object" || value === null) return false;
  const v = value as Record<string, unknown>;
  if (typeof v.keys !== "object" || v.keys === null) return false;
  const daily = v.daily as Record<string, unknown> | undefined;
  if (typeof daily !== "object" || daily === null) return false;
  if (daily.day !== null && typeof daily.day !== "string") return false;
  return typeof daily.counts === "object" && daily.counts !== null;
}
