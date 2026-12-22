# server/ — Tom Riddle's Diary 安全后端（计划 G）

让 Release / TestFlight / App Store 版本里的「魂」能说话，同时让永久的模型 API key（现在是 DeepSeek 的）**只存在服务器上**，永远不进 App 包。

- 服务器只转发、不保存：不存、不记日记内容、图片、模型回应。
- 防盗用靠 Apple **App Attest**（证明请求来自真的 App）加按设备限流，不做用户登录。
- 一份 TypeScript 代码，两种运行方式：
  - **Cloudflare Workers**（海外后端 + 隐私政策页 + 支持页，第一期对外）：`src/entry-worker.ts`，状态放在一个全局 Durable Object（SQLite 存储）里。
  - **上海腾讯云 Node 20**（第一期只在本机 `127.0.0.1:8787`，备案通过后再对外）：`src/entry-node.ts`，状态放在 `/opt/tomriddlesdiary/var/state.json`。
- **零运行时依赖**：持有 key 的进程不带任何第三方包。`package.json` 里只有精确版本的开发依赖（TypeScript、Node 类型、wrangler、Workers 类型）。
- 不会被编进 App：`server/` 不在 Xcode 工程的同步文件组里。

## 目录

```
server/
  src/
    app.ts              六条路由的核心（Workers 与 Node 共用）
    settings.ts         所有可调参数的唯一定义处（单位、来源、「未经测量」说明）
    config.ts           读部署环境变量、校验必填、算临时放行开关
    bytes.ts            Base64 / 哈希 / HMAC 小工具（只用 Web 标准 API）
    log.ts              每请求一行的元数据日志
    forward.ts          白名单重拼上游请求体、调上游、瘦身回应
    store.ts            存储接口；store-memory.ts（测试）、store-file.ts（上海）、store-durable.ts（Workers）
    attest/             App Attest 校验：der.ts、cbor.ts、apple-root.ts、certificates.ts、attestation.ts、assertion.ts
    privacy/            对外静态页（隐私政策、支持页）：markdown.ts、page.ts
    generated/          构建时生成的隐私政策与支持页原文（gitignored）
    entry-node.ts       上海入口
    entry-worker.ts     Workers 入口
  test/                 node:test 单元测试；fixtures/ 是 Apple 官方样例
  scripts/embed-privacy.mjs   构建时把 docs/privacy-policy*.md 与 docs/support*.md 嵌进代码
  deploy/               systemd 服务、环境文件模板、只读快照、写 key 脚本、第二期 Caddyfile 模板
  wrangler.toml         Workers 配置
```

## 协议

所有地址 `https://<host>`。客户端按同一张表写（字段名、状态码、头名一字不差）。

| 接口 | 请求 | 成功 | 失败 |
|---|---|---|---|
| `GET /v1/challenge` | 无 | `200 {"challenge":"<32 字节随机数 base64url 无填充>","expiresInSeconds":300}` | `503 {"error":"busy"}` |
| `POST /v1/attest` | `{"keyId":"<base64>","attestation":"<base64>","challenge":"<上一步拿到的>"}` | `204` | `400 bad_request`；`401 {"error":"attestation_invalid","reason":"<原因>"}`；`409 challenge_unknown`；`413 too_large`；`503 attest_not_configured`（Team ID 没填） |
| `POST /v1/chat` | 头 `X-TRD-Key-Id` + `X-TRD-Assertion`（base64）；**或**（只在临时放行开着时）`X-TRD-Install-Id`（UUID）。体：`{"challenge":"...","chat":{"messages":[...],"temperature":0.85,"max_tokens":300}}` | `200 {"choices":[{"message":{"content":"..."},"finish_reason":"stop"}]}`，头 `X-TRD-Attest: verified` 或 `bypassed` | `400 bad_request`；`401 unknown_key` / `attestation_required` / `assertion_invalid`；`409 challenge_unknown`；`413 too_large`；`429 daily_limit`；`502 {"error":"upstream","status":<n>}`；`504 upstream_timeout` |
| `GET /privacy` | `?lang=en` / `?lang=zh` 优先；没带时 `Accept-Language` 以 en 开头 → 英文，否则中文。App 与 App Store Connect 都带 `?lang=` | `200 text/html; charset=utf-8` | `404 privacy_not_published` |
| `GET /support` | 同 `/privacy`。原文 `docs/support.md`、`docs/support.en.md`（联系邮箱与常见问题；App Store Connect 的 Support URL） | `200 text/html; charset=utf-8` | `404 support_not_published` |
| `GET /healthz` | 无 | `200 {"ok":true}`（不暴露放行状态） | — |

失败体都是 `{"error":"<上表里的词>"}`。未知路径 `404 not_found`，方法不对 `405 method_not_allowed`，意外异常 `500 internal`（不带异常信息）。

两条和客户端必须一致的约定：

- **attest 的 clientDataHash = SHA256(challenge 字符串的 UTF-8 字节)**。App 调 `attestKey(_:clientDataHash:)` 时传这个值。（Apple 样例对象当时传的是 challenge 原文，所以单元测试里用原文校验样例；`verifyAttestation` 因此接受调用方给的 clientDataHash，见 `src/attest/attestation.ts` 文件头。）
- **chat 的 assertion 签的是整个请求体的原始字节**（`generateAssertion` 的 clientDataHash = SHA256(请求体字节)）。服务端对收到的原始字节验签，验过才 JSON 解析、消费里面的 challenge。

客户端还依赖一条顺序：`/v1/attest` **先看 Team ID、再看请求体**。客户端在生成 key、请 Apple 证明之前，先发一个空体 `{}` 探测：Team ID 没填回 `503 attest_not_configured`（客户端改带 Install-Id，不去找 Apple），填了回 `400 bad_request`（客户端继续做真正的 attest）。`test/app.test.ts` 锁住了这两种回应。

`/v1/chat` 的处理顺序：体积 → 证明（有 assertion 头：查 key → 验签、RP ID、counter 必须大于已存值 → 解析体 → 消费 challenge → 存新 counter；没有 assertion 头：放行开着且 Install-Id 是合法 UUID → 解析体 → 消费 challenge；都不满足 → 401 `attestation_required`）→ 校验 chat 形状 → 设备日上限 →（只放行的请求）放行全体日上限 → 转发。全体日上限放在最后扣，形状不对（400）和本设备已超限（429）的请求不消耗大家共用的额度。**带了 assertion 但验不过，一律 401，放行开关不会把失败的证明降级成放行。**

转发给上游的体只由服务端拼：`model` 用服务端配置（客户端的丢掉）；`messages` 只收 `system`/`user`，内容只收字符串、`{type:"text"}`、`{type:"image_url", image_url:{url:"data:image/png;base64,..."}}`（只收 data: 地址）；`temperature` 夹到 [0, 1.5]；`max_tokens` 取 min(客户端值, 300)；固定 `stream:false`、`thinking:{type:"disabled"}`。上游非 200 → 我们回 502 只带状态码，不带上游响应体。

## 存什么、记什么

- 存：未用的 challenge（几分钟过期；上海只在内存，Workers 在 DO 里）；每个已 attest 的 key 的 `{publicKey, counter, env, createdAt}`；每设备每天的请求计数；放行模式的全局日计数。只保留当天的计数。
- 不存：任何请求体、图片、模型回应、attestation receipt（第一期不做 Apple 欺诈评估）。
- 日志：每个请求一行 JSON，只有 7 个字段：`{"t":ISO时间,"route":"/v1/chat","status":200,"ms":1234,"upstream":200,"attest":"verified|bypassed|none|rejected:<原因>|error:<异常类名>","dev":"<12 位>"}`。意外异常只记类名（如 `error:TypeError`），不记异常信息。`dev` 是 HMAC-SHA256(`LOG_HASH_SALT`, keyId 或 `install:`+Install-Id) 的前 12 位。不写请求头、请求体、IP、上游回应。未知路径记成 `other`。
- Workers 的 `observability` 在 `wrangler.toml` 里关掉了（Cloudflare 的调用日志会带请求头和来访 IP）。排查用 `npx wrangler tail` 实时看；上海用 `journalctl -u tomriddlesdiary-backend`。

## 配置

**行为参数**全在 `src/settings.ts`，改了要重新部署。限流类都**未经测量**（第一期没有真实使用数据），推算依据写在文件里：

| 参数 | 值 | 说明 |
|---|---|---|
| `dailyRequestsPerDevice` | 80 次/设备/UTC 日 | 未经测量：一天 30 轮 × 每轮最多 2 次 + 20 次记忆压缩 |
| `bypassDailyTotal` | 300 次/UTC 日 | 未经测量：放行模式下所有设备合计；也是放行被盗用时的最坏日损失上限 |
| `bypassMaxDays` | 14 天 | 放行截止时间离**这一版构建**超过它就当配置错误、按关闭处理 |
| `challengeTtlSeconds` | 300 秒 | 未经测量 |
| `maxOutstandingChallenges` | 10000 个 | 未经测量：防刷 /v1/challenge |
| `maxBodyBytes` | 4 MiB | 未经测量：一轮笔迹 PNG 的 base64 + 文字 |
| `maxTokensCap` | 300 | 与客户端 `InteractionSettings.oracleRequest.maxTokens` 一致 |
| `temperatureRange` | [0, 1.5] | 未经测量的护栏 |
| `upstreamTimeoutMs` | 18000 毫秒 | 必须小于客户端单次超时 20 秒 |
| `UPSTREAMS` | `deepseek` / `tencent-sg` / `tencent-us` | 每家的地址、模型名、key 放在哪个变量；用哪家由部署变量 `UPSTREAM` 选，见「换上游」 |
| `appleBundleId` | `com.yuan7407.tomriddlesdiary` | App ID = TeamID.bundleID |
| `acceptedAttestEnvironments` | `["production"]` | TestFlight 与 App Store 都是 production |

**部署变量**（Workers：`wrangler.toml [vars]` + secret；上海：`/opt/tomriddlesdiary/etc/backend.env`，模板 `deploy/backend.env.example`）：

| 变量 | 必填 | 说明 |
|---|---|---|
| `UPSTREAM` | 否 | 日记转发给哪一家，空 = `deepseek`。写错名字按配置错误处理，不退回默认 |
| `DEEPSEEK_API_KEY` | `UPSTREAM` 是 deepseek 时必填（secret） | 缺了 Node 启动即退出、Workers 回 500 `misconfigured`；错误信息只写变量名 |
| `TOKENHUB_API_KEY` | `UPSTREAM` 是 tencent-* 时必填（secret） | 腾讯云 TokenHub 的 key，按地域独立，新加坡和硅谷不通用 |
| `LOG_HASH_SALT` | 是（secret） | 随机 32 字节 |
| `APPLE_TEAM_ID` | **待填** | 空 = App Attest 未配置：`/v1/attest` 回 503，启动日志写「Team ID 待填」 |
| `ATTEST_BYPASS_UNTIL` | 否 | 临时放行开关，默认空 = 关，见下节 |
| `PORT`、`STATE_FILE` | 仅 Node | 8787；`/opt/tomriddlesdiary/var/state.json` |

## 换上游（DeepSeek ↔ 腾讯云 TokenHub）

换上游等于换了「谁收到日记」，所以代码只占一半，另一半是告诉用户。**先改文案，再切开关。**

1. 在腾讯云国际站开通 TokenHub，选地域（新加坡或硅谷）建 key，把 Zero Data Retention 打开（[快速开始](https://www.tencentcloud.com/document/product/1300/78939)、[数据协议](https://www.tencentcloud.com/document/product/1300/78953)）。
2. 改用户看得到的公司名，一处都不能漏：
   - App 同意书 `Sources/Configuration/ConsentSettings.swift`（中英文在 `Sources/Localizable.xcstrings`），并把 `noticeVersion` 加一，让用户重新同意；
   - 隐私政策第 3、4、7 节和支持页（`docs/` 四个文件）；
   - App Store Connect 里的审核备注和描述。
3. 你本人：`npx wrangler secret put TOKENHUB_API_KEY`。
4. `wrangler.toml` 的 `UPSTREAM` 改成 `tencent-sg` 或 `tencent-us`，重新部署。启动日志那一行会写「上游：…」。
5. 用同一句测试话走一遍，再重跑真模型实测（`PersonaLiveEvalTests`）：人设是照 DeepSeek 调的，换了模型语气和「关照」的判断都要重看。

**现状（2026-12-22）**：腾讯云两个预设只对过官方文档，没有发过真实请求；第 1 步的 key 到手后要先验证看图和关思考两项。

## 临时放行开关（ATTEST_BYPASS_UNTIL）

**用途**：Team ID 还没下来时，App Attest 没法配置，Release 包就说不了话。这个开关让 TestFlight 内部测试的几天里，没有 attest 的请求也能用。

**用法**：填一个 ISO 8601 UTC 时间（必须带 `Z`，如 `2026-12-22T00:00:00Z`）。现在早于它、且离**这一版的构建时间**不超过 14 天才算开着；过了时间自动关。写错格式、已过期、超过 14 天都按**关闭**处理，并在启动日志里写明原因。构建时间由 `scripts/embed-privacy.mjs` 在 `npm run build` / `npm run deploy:worker` 时写进 `src/generated/build-info.ts`。

- Workers：`npm run deploy:worker -- --var ATTEST_BYPASS_UNTIL:2026-12-22T00:00:00Z`。以后任何一次不带 `--var` 的重新部署都会把它关掉（这是安全的方向）。
- 上海：改环境文件里那一行，`systemctl restart tomriddlesdiary-backend`。如果截止时间离服务器上那份 `dist/` 的构建已超过 14 天，重启后仍是关，要在本机重新 `npm run build` 并重传 `dist/`（启动日志会写「离这一版构建超过 14 天」）。

**风险（请一定读）**：

- 开着时，**任何人**只要照协议发请求、带一个随便编的 UUID，就能用这台后端调 DeepSeek，花的是你的额度。上限是 `bypassDailyTotal`（300 次/天），按设备的 80 次/天也照样算。
- 放行的请求在日志和响应头里都标 `bypassed`，不会被当成「已校验」。
- 只该在 Team ID 到位前、给 TestFlight 内部测试的几天里开。**提交 App Store 审核前必须关掉并填好 Team ID。**
- 14 天的护栏按构建时间判定，不按「加载配置那一刻」：Node 重启、Workers 换 isolate 都会重新加载配置，若按当时的时间算，一个写得过远的日期会在剩余不到 14 天时自己变成开着。现在过远的日期在这一版里永远是关。
- 上海那台在备案前不对外，那边开放行只影响本机内测。

## 本地开发与测试

```bash
cd server
npm ci
npm test            # 先构建（嵌入隐私政策 + tsc），再跑 dist/test/*.test.js
npm run typecheck   # 两份 tsconfig：Node 侧 + Workers 侧（Workers 侧不带 Node 类型，核心误用 Node API 会报错）
npx wrangler deploy --dry-run --outdir /tmp/trd-worker-dryrun   # 只打包，不需要登录
cp .dev.vars.example .dev.vars && npx wrangler dev --port 8788  # 本地 Workers，用假值
```

测试覆盖：Apple 官方样例 attestation 逐步通过且中间值等于官方期望值、8 种篡改各以对应原因被拒；自造 assertion 通过与各种被拒；五条路由的状态码；限流、体积、challenge 一次性；上游收到的是服务端拼的体；日志与响应里没有日记内容、图片、上游回应正文与 key；FileStore 持久化与权限 600；真实 HTTP 往返。

Apple 文档与样例自身不一致的两处（测试按规则与实际值断言，见 `test/fixtures/apple-attestation-sample.json` 的 notes）：公钥 SHA256 的期望值 `inGjK2…` 算不出来，实际等于 keyId；bundle version 文档写 `1.0`，样例里实际是 `1`。

## 部署

完整命令清单与确认点在 `.agents/tasks/plan-g-backend/plan.md` 第 2 节（运行目录，不进 Git）。**任何写服务器或上线的操作都要先经你确认。** 要点：

### Cloudflare Workers（海外）

1. 你本人：`npx wrangler login`（浏览器授权）；`npx wrangler secret put DEEPSEEK_API_KEY`（粘贴 key）。
2. `openssl rand -base64 32 | npx wrangler secret put LOG_HASH_SALT`。
3. 准备隐私政策与支持页原文：`docs/privacy-policy.md`、`docs/privacy-policy.en.md`、`docs/support.md`、`docs/support.en.md`，或用 `PRIVACY_ZH` / `PRIVACY_EN` / `SUPPORT_ZH` / `SUPPORT_EN` 指向别处。缺了构建会打醒目警告、对应页回 404。
4. `npm run deploy:worker`（放行关着），或带 `-- --var ATTEST_BYPASS_UNTIL:<UTC 时间>`。
5. 验证：`/v1/challenge` 200 且证书有效；未证明的 `/v1/chat` 401；`/privacy`、`/support` 200。

### 上海腾讯云（第一期只在本机）

新增的东西全部在这里，不碰服务器上其它项目：

| 东西 | 位置 |
|---|---|
| 系统用户 | `tomriddlesdiary`（无登录 shell，家目录 `/opt/tomriddlesdiary`） |
| 代码 | `/opt/tomriddlesdiary/app`（root 所有、服务用户只读；只有 `dist/` 与 `package.json`） |
| 环境文件 | `/opt/tomriddlesdiary/etc/backend.env`（600，属 `tomriddlesdiary`） |
| 状态 | `/opt/tomriddlesdiary/var/state.json`（600） |
| systemd | `/etc/systemd/system/tomriddlesdiary-backend.service`（唯一在 /opt/tomriddlesdiary 外的文件） |
| 进程/端口 | `/usr/bin/node …/dist/src/entry-node.js`，只听 `127.0.0.1:8787`；限内存 256M、CPU 50% |

步骤：部署前快照 `ssh … 'bash -s' < deploy/snapshot.sh > before.txt` → 建用户与目录 → 本机 `npm run build` 后只传 `dist` 与 `package.json`（服务器上不装 npm 包）→ 在服务器上生成不含 key 的环境文件 → 你本人 `bash server/deploy/put-key.sh` 写 key → 装 systemd 服务并 `systemd-analyze verify` → 在服务器上用 Node 20 跑 `node --test dist/test/*.test.js` → 本机内部 curl 验证 → 部署后快照并 diff。

## 上架前必须通过的检查

这些在本机做不了或还没做，第一次有 Team ID、第一次部署时逐项核对，任何一项不过都不要提交审核：

1. **bundle ID 两边一致**：`src/settings.ts` 的 `appleBundleId` 是 `com.yuan7407.tomriddlesdiary`；本分支 App 的 bundle ID 还是 Xcode 占位值，由 `feature/launch-readiness` 改。合并之后核对 `xcodebuild -showBuildSettings -configuration Release | grep PRODUCT_BUNDLE_IDENTIFIER` 与它一字不差，否则所有 attest 都会以 `app_id_mismatch` 被拒。
2. **Release 签名里真有 App Attest 权限**：本机构建用 `CODE_SIGNING_ALLOWED=NO`，不生成 `.xcent`，只核对过构建设置。有 Team 后第一次 Archive，核对 `codesign -d --entitlements - <归档里的 .app>` 里有 `com.apple.developer.devicecheck.appattest-environment = production`。
3. **assertion 签名约定在真机上成立**：服务端的 assertion 校验只用测试里自造的签名验过（Apple 没给 assertion 样例）。填好 Team ID、关掉放行后，用 TestFlight 真机写一轮，`npx wrangler tail` 里那一行的 `attest` 必须是 `verified`、响应头 `X-TRD-Attest: verified`。如果是 `rejected:bad_signature`，说明约定不对，所有已 attest 的设备都会 401。
4. **Durable Object 存储逐项手测**（`BackendState` 是手写 SQL，单元测试只覆盖内存与文件两种存储）：部署后用 curl 依次确认——同一个 challenge 用两次第二次回 409；放行开着时同一个 Install-Id 超过 `dailyRequestsPerDevice` 回 429（可临时把设置调小在 `wrangler dev` 里测）；真机 verified 之后再写一轮仍是 verified（counter 存住了、在增大）；`wrangler dev` 重启后已 attest 的 key 还认得。
5. **放行已关、Team ID 已填**：`wrangler.toml` 的 `APPLE_TEAM_ID` 非空；最后一次部署没带 `--var ATTEST_BYPASS_UNTIL`；`wrangler tail` 的启动行写「临时放行：关闭」。

## 停用与回滚

- Workers 临时停：`npx wrangler rollback`（回上一版）。彻底下线：`npx wrangler delete`（地址失效，隐私政策页也没了，App Store Connect 里的网址要先换）。关放行：不带 `--var` 重新 `npm run deploy:worker`。
- 上海停：`systemctl disable --now tomriddlesdiary-backend`。完全移除（另需确认）：`systemctl disable --now tomriddlesdiary-backend; rm /etc/systemd/system/tomriddlesdiary-backend.service; systemctl daemon-reload; userdel tomriddlesdiary; rm -rf /opt/tomriddlesdiary`。
- 客户端：把 Release 配置里的后端地址清空，Release 回到「这本日记还没有连上能回应你的那一半」。

## 待你做的事

- **填 Team ID**：拿到后写进 `wrangler.toml` 的 `APPLE_TEAM_ID` 并重新部署；上海改环境文件后重启。之后按上一节逐项核对（真机 `verified`、`.xcent`、bundle ID 一致）。
- **关临时放行**：提交 App Store 审核前，不带 `--var` 重新部署 Workers；上海的 `ATTEST_BYPASS_UNTIL` 保持空。
- 把 `https://<Workers 地址>/privacy?lang=…` 与 `/support?lang=…` 填进 App Store Connect（英文本地化 `lang=en`、简体中文 `lang=zh`）。
- 备案通过后启动第二期（上海对外：Caddy + 证书 + 443，模板 `deploy/Caddyfile.example`）。

## 已知限制

- 同一台设备可以反复生成新 key 绕过按设备限额（第一期不做 Apple 欺诈评估，靠 DeepSeek 账户额度兜底）。
- Workers 免费档每次请求 CPU 时间有限，attest 那一次（三张证书验签）可能超；部署后看 Cloudflare 面板，超了要升付费档，由你定。
- 不做证书吊销检查（Apple 指南未要求）。
