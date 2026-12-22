// entry-worker.ts — Cloudflare Workers 入口（海外后端 + 隐私政策页 + 支持页）
//
// 所属：server/ Workers 专用入口，Node 侧不编译它；由 wrangler 自带的 esbuild 打包。
// 职责：从 Workers 的 env 取部署变量、装配同一份 createApp，并导出 Durable Object 类 BackendState。
// 为什么配置按 isolate 缓存：Workers 没有「启动」这一步，env 在一个 isolate 里不变；
// 第一次处理请求时加载并打一行 attest 状态（wrangler tail 能看到），之后复用。
// 为什么 Durable Object stub 与 app 每个请求现做：Workers 不允许一个请求里创建的 I/O 对象
// （stub 属于这一类）被另一个请求使用——本地 wrangler dev 实测，缓存 stub 后第二个请求就报
// 「Cannot perform I/O on behalf of a different request」。createApp 只是拼闭包，每次现做很便宜。
// 配置缺必填项时回 500 {"error":"misconfigured"}，并只打出缺了哪个变量名，不打任何值。

import { createApp } from "./app.js";
import { ConfigError, describeAttestStatus, loadConfig, type Config, type EnvTable } from "./config.js";
import { BUILT_AT_MS } from "./generated/build-info.js";
import { PRIVACY_EN, PRIVACY_ZH } from "./generated/privacy-text.js";
import { SUPPORT_EN, SUPPORT_ZH } from "./generated/support-text.js";
import { BackendState, DurableStoreClient } from "./store-durable.js";

export { BackendState };

interface Env {
  STATE: DurableObjectNamespace<BackendState>;
  UPSTREAM?: string;
  DEEPSEEK_API_KEY?: string;
  TOKENHUB_API_KEY?: string;
  LOG_HASH_SALT?: string;
  APPLE_TEAM_ID?: string;
  ATTEST_BYPASS_UNTIL?: string;
}

let cachedConfig: Config | null = null;

function configFor(env: Env): Config {
  if (cachedConfig) return cachedConfig;
  const table: EnvTable = {
    UPSTREAM: env.UPSTREAM,
    DEEPSEEK_API_KEY: env.DEEPSEEK_API_KEY,
    TOKENHUB_API_KEY: env.TOKENHUB_API_KEY,
    LOG_HASH_SALT: env.LOG_HASH_SALT,
    APPLE_TEAM_ID: env.APPLE_TEAM_ID,
    ATTEST_BYPASS_UNTIL: env.ATTEST_BYPASS_UNTIL,
  };
  cachedConfig = loadConfig(table, Date.now(), BUILT_AT_MS);
  console.log(`[tomriddlesdiary-backend] ${describeAttestStatus(cachedConfig)}`);
  return cachedConfig;
}

function handlerFor(env: Env): (request: Request) => Promise<Response> {
  const config = configFor(env);
  const store = new DurableStoreClient(env.STATE.get(env.STATE.idFromName("global")));
  return createApp({
    config,
    store,
    fetch: (input, init) => fetch(input, init),
    now: () => Date.now(),
    randomBytes: (length) => crypto.getRandomValues(new Uint8Array(length)),
    log: (line) => console.log(line),
    privacy: { zh: PRIVACY_ZH, en: PRIVACY_EN },
    support: { zh: SUPPORT_ZH, en: SUPPORT_EN },
  });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    let handler: (request: Request) => Promise<Response>;
    try {
      handler = handlerFor(env);
    } catch (error) {
      if (error instanceof ConfigError) {
        console.error(`[tomriddlesdiary-backend] 配置错误：${error.message}`);
        return new Response(JSON.stringify({ error: "misconfigured" }), {
          status: 500,
          headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
        });
      }
      throw error;
    }
    return handler(request);
  },
} satisfies ExportedHandler<Env>;
