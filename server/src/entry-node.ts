// entry-node.ts — 上海服务器上的入口：Node 20 自带 http，只绑 127.0.0.1
//
// 所属：server/ Node 专用入口（Workers 侧不用）。把 Node 的 IncomingMessage 转成标准 Request，
// 交给与 Workers 同一份的 createApp，再把 Response 写回去。
// 为什么：
// - 只用 Node 自带模块与 /usr/bin/node（服务器上系统已装的 v20.20.0，不升级不替换），服务器上不跑 npm install。
// - 只绑 127.0.0.1：第一期上海不对外（备案前），对外要等第二期在前面加 Caddy 做 HTTPS。
// - 请求体边读边数，超过 maxBodyBytes 立刻停收、回 413 并断开，不把超大上传读完。
// - 启动时缺必填配置就打一行原因（不含任何值）并以非零码退出，让 systemd 显示失败，而不是带病运行。
// - SIGTERM（systemctl stop）时先停止接新连接、落盘，再退出。

import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { pathToFileURL } from "node:url";
import { createApp } from "./app.js";
import { toArrayBuffer } from "./bytes.js";
import { ConfigError, describeAttestStatus, loadConfig } from "./config.js";
import { BUILT_AT_MS } from "./generated/build-info.js";
import { PRIVACY_EN, PRIVACY_ZH } from "./generated/privacy-text.js";
import { SUPPORT_EN, SUPPORT_ZH } from "./generated/support-text.js";
import { FileStore } from "./store-file.js";

export interface NodeServerOptions {
  readonly handler: (request: Request) => Promise<Response>;
  readonly host: string;
  /** 0 = 让系统挑一个空闲端口（测试用）。 */
  readonly port: number;
  readonly maxBodyBytes: number;
}

export interface RunningServer {
  readonly server: Server;
  readonly port: number;
  close(): Promise<void>;
}

function toHeaders(req: IncomingMessage): Headers {
  const headers = new Headers();
  for (const [name, value] of Object.entries(req.headers)) {
    if (value === undefined) continue;
    headers.set(name, Array.isArray(value) ? value.join(", ") : value);
  }
  return headers;
}

async function writeResponse(res: ServerResponse, response: Response, closeAfter: boolean): Promise<void> {
  const headers: Record<string, string> = {};
  response.headers.forEach((value, name) => {
    headers[name] = value;
  });
  if (closeAfter) headers.connection = "close";
  const body = Buffer.from(await response.arrayBuffer());
  res.writeHead(response.status, headers);
  res.end(body);
}

/** 起一个 HTTP 服务，把每个请求交给 handler。 */
export function startNodeServer(options: NodeServerOptions): Promise<RunningServer> {
  const server = createServer((req, res) => {
    const method = (req.method ?? "GET").toUpperCase();
    // URL 的主机部分固定写 127.0.0.1：Host 头是客户端给的，不拿它拼任何东西。
    const url = new URL(req.url ?? "/", "http://127.0.0.1");
    const dispatch = (body: Uint8Array | null, closeAfter: boolean) => {
      const request = new Request(url, { method, headers: toHeaders(req), body: body ? toArrayBuffer(body) : undefined });
      options
        .handler(request)
        .then((response) => writeResponse(res, response, closeAfter))
        .catch(() => {
          if (!res.headersSent) res.writeHead(500, { "content-type": "application/json; charset=utf-8" });
          res.end('{"error":"internal"}');
        })
        .finally(() => {
          // 超限时等响应真正写完再断开，客户端才能先收到 413。
          if (closeAfter) res.once("finish", () => req.destroy());
        });
    };

    if (method === "GET" || method === "HEAD") {
      req.resume();
      req.on("end", () => dispatch(null, false));
      return;
    }
    const chunks: Buffer[] = [];
    let total = 0;
    let overflowed = false;
    req.on("data", (chunk: Buffer) => {
      if (overflowed) return;
      total += chunk.length;
      chunks.push(chunk);
      if (total > options.maxBodyBytes) {
        // 超限：带着「比上限多一点」的体交给 app，由它统一回 413 并记日志；随后断开连接。
        overflowed = true;
        req.pause();
        dispatch(new Uint8Array(Buffer.concat(chunks).subarray(0, options.maxBodyBytes + 1)), true);
      }
    });
    req.on("end", () => {
      if (!overflowed) dispatch(new Uint8Array(Buffer.concat(chunks)), false);
    });
  });

  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(options.port, options.host, () => {
      const address = server.address();
      const port = typeof address === "object" && address ? address.port : options.port;
      resolve({
        server,
        port,
        close: () => new Promise<void>((done) => server.close(() => done())),
      });
    });
  });
}

/** systemd 启动的主流程。 */
async function main(): Promise<void> {
  let config;
  try {
    config = loadConfig(process.env, Date.now(), BUILT_AT_MS);
  } catch (error) {
    if (error instanceof ConfigError) {
      console.error(`[tomriddlesdiary-backend] 启动失败：${error.message}`);
      process.exit(1);
    }
    throw error;
  }
  const stateFile = (process.env.STATE_FILE ?? "").trim();
  if (!stateFile) {
    console.error("[tomriddlesdiary-backend] 启动失败：缺少必填的环境变量 STATE_FILE");
    process.exit(1);
  }
  const portRaw = (process.env.PORT ?? "").trim();
  const port = portRaw ? Number(portRaw) : config.settings.nodeDefaultPort;
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    console.error("[tomriddlesdiary-backend] 启动失败：PORT 必须是 1–65535 的整数");
    process.exit(1);
  }

  const store = new FileStore(stateFile);
  const handler = createApp({
    config,
    store,
    fetch: (input, init) => fetch(input, init),
    now: () => Date.now(),
    randomBytes: (length) => crypto.getRandomValues(new Uint8Array(length)),
    log: (line) => process.stdout.write(`${line}\n`),
    privacy: { zh: PRIVACY_ZH, en: PRIVACY_EN },
    support: { zh: SUPPORT_ZH, en: SUPPORT_EN },
  });
  const running = await startNodeServer({ handler, host: "127.0.0.1", port, maxBodyBytes: config.settings.maxBodyBytes });
  console.log(`[tomriddlesdiary-backend] 已启动，监听 127.0.0.1:${running.port}；${describeAttestStatus(config)}`);

  const shutdown = () => {
    running.close().finally(() => {
      store.flush();
      process.exit(0);
    });
    // 有长连接迟迟不断时，最多等 nodeShutdownGraceMs 就落盘退出。
    setTimeout(() => {
      store.flush();
      process.exit(0);
    }, config.settings.nodeShutdownGraceMs).unref();
  };
  process.on("SIGTERM", shutdown);
  process.on("SIGINT", shutdown);
}

// 只有被直接执行（node dist/src/entry-node.js）时才启动；被测试 import 时不启动。
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  void main();
}
