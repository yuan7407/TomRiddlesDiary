// apple-root.ts — 内嵌的 Apple App Attestation Root CA 证书
//
// 所属：server/ 核心 · App Attest 校验。
// 来源：Apple Private PKI 页 https://www.apple.com/certificateauthority/private/
//       （Apple_App_Attestation_Root_CA.pem），规划步骤离线保存后原样抄入，抓取日期 2026-12-15。
// SHA-256 指纹（整张 DER 证书）：
//   1C:B9:82:3B:A2:8B:A6:AD:2D:33:A0:06:94:1D:E2:AE:4F:51:3E:F1:D4:E8:31:B9:F7:E0:FA:7B:62:42:C9:32
// 有效期 2020-03-18 到 2045-03-15。
// 为什么写进 .ts 字符串、不建 .pem 文件：仓库根 .gitignore 忽略 *.pem；
// 而且根证书是校验链的锚点，放在代码里随版本走、改动可审。
// 校验时会先算这张证书的指纹并与 APPLE_ROOT_SHA256_HEX 比对，防止有人改了 PEM 而没人发现。

import { fromBase64 } from "../bytes.js";

export const APPLE_APP_ATTESTATION_ROOT_CA_PEM = `-----BEGIN CERTIFICATE-----
MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYw
JAYDVQQDDB1BcHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwK
QXBwbGUgSW5jLjETMBEGA1UECAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNa
Fw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMMHUFwcGxlIEFwcCBBdHRlc3RhdGlv
biBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYDVQQIDApDYWxpZm9y
bmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdh
NbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9au
Yen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/
MB0GA1UdDgQWBBSskRBTM72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYw
CgYIKoZIzj0EAwMDaAAwZQIwQgFGnByvsiVbpTKwSga0kP0e8EeDS4+sQmTvb7vn
53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3VcE3iexZZtKeYnpqtijV
oyFraWVIyd/dganmrduC1bmTBGwD
-----END CERTIFICATE-----`;

/** 根证书 DER 的 SHA-256 指纹（十六进制小写，无冒号）。 */
export const APPLE_ROOT_SHA256_HEX = "1cb9823ba28ba6ad2d33a006941de2ae4f513ef1d4e831b9f7e0fa7b6242c932";

/** PEM 转 DER 字节。 */
export function pemToDer(pem: string): Uint8Array {
  const body = pem
    .replace(/-----BEGIN CERTIFICATE-----/, "")
    .replace(/-----END CERTIFICATE-----/, "")
    .replace(/\s+/g, "");
  return fromBase64(body);
}

/** Apple 根证书的 DER 字节。 */
export const APPLE_ROOT_DER: Uint8Array = pemToDer(APPLE_APP_ATTESTATION_ROOT_CA_PEM);
