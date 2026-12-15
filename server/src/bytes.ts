// bytes.ts — 字节、Base64、哈希的小工具
//
// 所属：server/ 核心（Workers 与 Node 共用），只用 Web 标准 API（TextEncoder、crypto.subtle、atob/btoa）。
// 为什么自己写：服务端零运行时依赖（持有 key 的进程不带第三方包），
// 而 Node 的 Buffer 在 Workers 里没有，所以统一用 Uint8Array。
// Base64 解码是严格的：非法字符、长度不对一律抛错，不做「尽量解」——
// 证明材料解错一位就该被拒，不能被宽松解码悄悄修正。

const encoder = new TextEncoder();

/** 字符串转 UTF-8 字节。 */
export function utf8(text: string): Uint8Array {
  return encoder.encode(text);
}

/** 标准 Base64 编码（带填充）。 */
export function toBase64(bytes: Uint8Array): string {
  let binary = "";
  // 分块拼接，避免 String.fromCharCode(...大数组) 爆调用栈（4 MiB 图片会触发）。
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}

/** Base64url 编码（无填充），用于 challenge：可以原样放进 URL 与请求头。 */
export function toBase64Url(bytes: Uint8Array): string {
  return toBase64(bytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const BASE64_PATTERN = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;

/**
 * 严格解码标准 Base64（必须带正确填充）。
 * 失败边界：空串返回空数组；任何非法输入抛 `Error("base64")`。
 */
export function fromBase64(text: string): Uint8Array {
  if (!BASE64_PATTERN.test(text)) throw new Error("base64");
  const binary = atob(text);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

/** 依次拼接多段字节。 */
export function concatBytes(...parts: Uint8Array[]): Uint8Array {
  const total = parts.reduce((sum, p) => sum + p.length, 0);
  const out = new Uint8Array(total);
  let offset = 0;
  for (const p of parts) {
    out.set(p, offset);
    offset += p.length;
  }
  return out;
}

/** 逐字节比较。证明材料都是公开数据或哈希，不需要常数时间比较。 */
export function bytesEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
  return true;
}

/**
 * 把 Uint8Array 变成独立的 ArrayBuffer。
 * 为什么需要：subarray 共享底层缓冲区，直接交给 crypto.subtle 会把整块缓冲区都算进去；
 * 而 TS 5.9 的 BufferSource 类型也不接受可能是 SharedArrayBuffer 的视图。
 */
export function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const copy = new Uint8Array(bytes.length);
  copy.set(bytes);
  return copy.buffer;
}

/** SHA-256 摘要。 */
export async function sha256(bytes: Uint8Array): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", toArrayBuffer(bytes)));
}

/** 十六进制小写编码。 */
export function toHex(bytes: Uint8Array): string {
  let out = "";
  for (const b of bytes) out += b.toString(16).padStart(2, "0");
  return out;
}

/** HMAC-SHA256(key, message)，返回十六进制。用于设备匿名标识。 */
export async function hmacSha256Hex(key: string, message: string): Promise<string> {
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    toArrayBuffer(utf8(key)),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const mac = await crypto.subtle.sign("HMAC", cryptoKey, toArrayBuffer(utf8(message)));
  return toHex(new Uint8Array(mac));
}
