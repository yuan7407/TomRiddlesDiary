// cbor.ts — 最小 CBOR 解码器
//
// 所属：server/ 核心 · App Attest 校验。只用 Uint8Array。
// 为什么自己写、为什么只支持这几种类型：attestation 对象、assertion 对象、COSE 公钥
// 与 authenticatorData 的扩展字典只用到无符号整数、负整数、字节串、文本串、数组、映射。
// 其它类型（浮点、标签、不定长、简单值）App Attest 里不会出现；遇到就明确抛 CborError，
// 不猜测含义。返回值：映射统一解成 Map（键可能是整数，比如 COSE 的 -2、-3）。

export class CborError extends Error {
  override name = "CborError";
}

export type CborValue = number | Uint8Array | string | CborValue[] | Map<CborValue, CborValue>;

const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: false });

interface Cursor {
  buf: Uint8Array;
  pos: number;
}

function take(c: Cursor, n: number): Uint8Array {
  if (c.pos + n > c.buf.length) throw new CborError("截断");
  const out = c.buf.subarray(c.pos, c.pos + n);
  c.pos += n;
  return out;
}

function readArgument(c: Cursor, info: number): number {
  if (info < 24) return info;
  const size = info === 24 ? 1 : info === 25 ? 2 : info === 26 ? 4 : info === 27 ? 8 : 0;
  if (size === 0) throw new CborError("不支持不定长或保留的长度编码");
  const bytes = take(c, size);
  let n = 0;
  for (const b of bytes) n = n * 256 + b;
  if (!Number.isSafeInteger(n)) throw new CborError("整数超出安全范围");
  return n;
}

function readItem(c: Cursor, depth: number): CborValue {
  if (depth > 16) throw new CborError("嵌套过深");
  const initial = take(c, 1)[0]!;
  const major = initial >> 5;
  const info = initial & 0x1f;
  switch (major) {
    case 0:
      return readArgument(c, info);
    case 1:
      return -1 - readArgument(c, info);
    case 2:
      return take(c, readArgument(c, info));
    case 3:
      return decoder.decode(take(c, readArgument(c, info)));
    case 4: {
      const n = readArgument(c, info);
      const out: CborValue[] = [];
      for (let i = 0; i < n; i++) out.push(readItem(c, depth + 1));
      return out;
    }
    case 5: {
      const n = readArgument(c, info);
      const out = new Map<CborValue, CborValue>();
      for (let i = 0; i < n; i++) {
        const key = readItem(c, depth + 1);
        out.set(key, readItem(c, depth + 1));
      }
      return out;
    }
    default:
      throw new CborError(`不支持的 CBOR 主类型 ${major}`);
  }
}

/** 从 offset 解一个 CBOR 项，返回值与读完后的位置（authenticatorData 里 COSE 公钥后面还有扩展字典）。 */
export function decodeCborAt(buf: Uint8Array, offset: number): { value: CborValue; next: number } {
  const c: Cursor = { buf, pos: offset };
  const value = readItem(c, 0);
  return { value, next: c.pos };
}

/** 解一个必须恰好占满缓冲区的 CBOR 项。 */
export function decodeCbor(buf: Uint8Array): CborValue {
  const { value, next } = decodeCborAt(buf, 0);
  if (next !== buf.length) throw new CborError("尾部有多余字节");
  return value;
}

/** 取映射里以文本为键的值。 */
export function mapGet(value: CborValue, key: string | number): CborValue | undefined {
  if (!(value instanceof Map)) throw new CborError("期望映射");
  return value.get(key);
}

export function asBytes(value: CborValue | undefined, what: string): Uint8Array {
  if (!(value instanceof Uint8Array)) throw new CborError(`期望字节串：${what}`);
  return value;
}

export function asText(value: CborValue | undefined, what: string): string {
  if (typeof value !== "string") throw new CborError(`期望文本：${what}`);
  return value;
}
