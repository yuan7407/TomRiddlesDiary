// der.ts — 最小 DER（ASN.1）读取器
//
// 所属：server/ 核心 · App Attest 校验。只用 Uint8Array，不依赖任何运行时 API。
// 为什么自己写：Workers 没有 Node 的 X509Certificate，现成的 ASN.1 包依赖链长；
// App Attest 只需要读 X.509 证书的少数字段和一个扩展，几十行就够。
// 只支持 DER（确定长度）；遇到不定长、截断、长度越界一律抛 DerError，不做容错——
// 证书里任何一位解析不了都该让校验失败。

export class DerError extends Error {
  override name = "DerError";
}

/** 一个 TLV（tag-length-value）节点。bytes 是整段 TLV，value 是内容部分。 */
export interface Tlv {
  /** 标签类：0 universal，1 application，2 context-specific，3 private。 */
  readonly tagClass: number;
  readonly constructed: boolean;
  /** 标签号（已处理高标签号形式）。 */
  readonly tagNumber: number;
  /** 整段 TLV 的字节（含头部）。证书签名校验要用 tbsCertificate 的整段原始字节。 */
  readonly bytes: Uint8Array;
  /** 内容字节。 */
  readonly value: Uint8Array;
}

// 常用 universal 标签号。
export const TAG = {
  BOOLEAN: 1,
  INTEGER: 2,
  BIT_STRING: 3,
  OCTET_STRING: 4,
  OID: 6,
  UTF8_STRING: 12,
  SEQUENCE: 16,
  SET: 17,
  UTC_TIME: 23,
  GENERALIZED_TIME: 24,
} as const;

function byteAt(buf: Uint8Array, i: number): number {
  const b = buf[i];
  if (b === undefined) throw new DerError("截断");
  return b;
}

/** 从 offset 读一个 TLV，返回节点与下一个节点的起点。 */
export function readTlv(buf: Uint8Array, offset = 0): { tlv: Tlv; next: number } {
  let i = offset;
  const first = byteAt(buf, i++);
  const tagClass = first >> 6;
  const constructed = (first & 0x20) !== 0;
  let tagNumber = first & 0x1f;
  if (tagNumber === 0x1f) {
    // 高标签号：后续每字节 7 位，最高位为 1 表示还有下一字节。
    tagNumber = 0;
    let b: number;
    let guard = 0;
    do {
      b = byteAt(buf, i++);
      tagNumber = tagNumber * 128 + (b & 0x7f);
      if (++guard > 4) throw new DerError("标签号过长");
    } while (b & 0x80);
  }
  let length = byteAt(buf, i++);
  if (length & 0x80) {
    const count = length & 0x7f;
    if (count === 0) throw new DerError("不支持不定长");
    if (count > 4) throw new DerError("长度字段过长");
    length = 0;
    for (let k = 0; k < count; k++) length = length * 256 + byteAt(buf, i++);
  }
  const end = i + length;
  if (end > buf.length) throw new DerError("长度越界");
  return {
    tlv: {
      tagClass,
      constructed,
      tagNumber,
      bytes: buf.subarray(offset, end),
      value: buf.subarray(i, end),
    },
    next: end,
  };
}

/** 读一个必须恰好占满整个缓冲区的 TLV（尾部多出字节也算错）。 */
export function readSingle(buf: Uint8Array): Tlv {
  const { tlv, next } = readTlv(buf, 0);
  if (next !== buf.length) throw new DerError("尾部有多余字节");
  return tlv;
}

/** 拆出构造类型节点的全部子节点。 */
export function children(tlv: Tlv): Tlv[] {
  if (!tlv.constructed) throw new DerError("不是构造类型");
  const out: Tlv[] = [];
  let i = 0;
  while (i < tlv.value.length) {
    const { tlv: child, next } = readTlv(tlv.value, i);
    out.push(child);
    i = next;
  }
  return out;
}

/** 断言节点是某个 universal 标签。 */
export function expectUniversal(tlv: Tlv | undefined, tagNumber: number, what: string): Tlv {
  if (!tlv || tlv.tagClass !== 0 || tlv.tagNumber !== tagNumber) throw new DerError(`期望 ${what}`);
  return tlv;
}

/** 把 OID 内容字节解码成点分字符串，例如 "1.2.840.113635.100.8.2"。 */
export function decodeOid(value: Uint8Array): string {
  if (value.length === 0) throw new DerError("空 OID");
  const parts: number[] = [];
  let n = 0;
  for (let i = 0; i < value.length; i++) {
    const b = value[i]!;
    n = n * 128 + (b & 0x7f);
    if (!(b & 0x80)) {
      parts.push(n);
      n = 0;
    } else if (i === value.length - 1) {
      throw new DerError("OID 截断");
    }
  }
  // 第一个子标识符编码了前两段：40 * X + Y（X 只能是 0、1、2）。
  const head = parts.shift()!;
  const x = head < 40 ? 0 : head < 80 ? 1 : 2;
  return [x, head - 40 * x, ...parts].join(".");
}

/**
 * 解码 UTCTime / GeneralizedTime，返回毫秒时间戳。
 * X.509 规定 2049 年以前用 UTCTime（两位年份，50–99 表示 19xx），之后用 GeneralizedTime。
 */
export function decodeTime(tlv: Tlv): number {
  const text = new TextDecoder().decode(tlv.value);
  let m: RegExpMatchArray | null;
  if (tlv.tagNumber === TAG.UTC_TIME) {
    m = text.match(/^(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/);
    if (!m) throw new DerError("UTCTime 格式不对");
    const yy = Number(m[1]);
    const year = yy >= 50 ? 1900 + yy : 2000 + yy;
    return Date.UTC(year, Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6]));
  }
  if (tlv.tagNumber === TAG.GENERALIZED_TIME) {
    m = text.match(/^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/);
    if (!m) throw new DerError("GeneralizedTime 格式不对");
    return Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6]));
  }
  throw new DerError("不是时间类型");
}

/**
 * DER 编码的 ECDSA 签名 SEQUENCE { r INTEGER, s INTEGER } 转成 WebCrypto 要的 r ‖ s 定长格式（IEEE P1363）。
 * `size` 是曲线的字节长度：P-256 为 32，P-384 为 48。
 */
export function derSignatureToP1363(der: Uint8Array, size: number): Uint8Array {
  const seq = expectUniversal(readSingle(der), TAG.SEQUENCE, "签名 SEQUENCE");
  const parts = children(seq);
  if (parts.length !== 2) throw new DerError("签名应有 r、s 两个整数");
  const out = new Uint8Array(size * 2);
  parts.forEach((part, index) => {
    let int = expectUniversal(part, TAG.INTEGER, "签名整数").value;
    // DER 整数为了表示正数可能多一个前导 0，去掉后再左侧补零到定长。
    while (int.length > 1 && int[0] === 0) int = int.subarray(1);
    if (int.length > size) throw new DerError("签名整数过长");
    out.set(int, index * size + (size - int.length));
  });
  return out;
}
