// log.ts — 每个请求一行的元数据日志
//
// 所属：server/ 核心。只拼字符串，输出交给注入的 sink（Node：stdout → journald；Workers：console → wrangler tail）。
// 为什么用固定字段的类型而不是「随便传个对象」：日志里绝不能出现日记内容、图片、模型回应、
// 请求头、IP 或 key。只接受这 7 个字段、并且逐个取值重新拼对象，
// 就算调用方不小心把整个请求塞进来，多出来的字段也写不进日志。
// 设备标识只写 HMAC-SHA256(盐, 设备 id) 的前 12 位十六进制：够在日志里区分设备，又反推不出 keyId。

import { hmacSha256Hex } from "./bytes.js";

/** 一行日志的全部字段。 */
export interface LogLine {
  /** 请求开始时间（ISO 8601 UTC）。 */
  readonly t: string;
  readonly route: string;
  readonly status: number;
  /** 处理耗时（毫秒）。 */
  readonly ms: number;
  /** 上游 HTTP 状态码；没调上游为 null，调了但超时或连不上为 0。 */
  readonly upstream: number | null;
  /** verified | bypassed | none | rejected:<原因> | error:<异常类名>（意外异常，只记类名不记 message） */
  readonly attest: string;
  /** 设备匿名标识（前 12 位）；没有设备概念的路由为 null。 */
  readonly dev: string | null;
}

/** 日志里设备标识保留的十六进制位数。 */
const DEVICE_PREFIX_LENGTH = 12;

/** 把一行日志序列化成 JSON。只取已知字段，其余一概不要。 */
export function formatLogLine(line: LogLine): string {
  return JSON.stringify({
    t: String(line.t),
    route: String(line.route),
    status: Number(line.status),
    ms: Number(line.ms),
    upstream: line.upstream === null ? null : Number(line.upstream),
    attest: String(line.attest),
    dev: line.dev === null ? null : String(line.dev).slice(0, DEVICE_PREFIX_LENGTH),
  });
}

/**
 * 设备匿名标识的完整十六进制（64 位）。日计数用完整值做桶名，日志只写前 12 位。
 * `deviceId` 是 keyId，或放行模式下的 "install:" + Install-Id。
 */
export function deviceHash(salt: string, deviceId: string): Promise<string> {
  return hmacSha256Hex(salt, deviceId);
}

/** 只记录已知路由名，未知路径一律记成 "other"，避免把扫描器乱拼的路径（可能含任意文本）写进日志。 */
export function routeLabel(pathname: string, known: readonly string[]): string {
  return known.includes(pathname) ? pathname : "other";
}
