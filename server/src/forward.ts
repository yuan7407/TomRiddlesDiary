// forward.ts — 按白名单重拼请求体、调上游、把回应瘦身
//
// 所属：server/ 核心。上游 fetch 由调用方注入（测试用假上游，线上用全局 fetch）。
// 为什么白名单重拼而不是原样转发：被改过的客户端可能塞别的模型名、开 thinking、
// 把 max_tokens 拉满、或者放一个远程图片地址让上游去拉。所以上游请求体只由服务端拼：
// model 用服务端配置；messages 只收 system/user 与文字/data: PNG 图片块；
// temperature 夹进范围；max_tokens 取 min(客户端值, 上限)；固定 stream:false 与 thinking:disabled（决策 74）。
// 为什么回应要瘦身：只回 content 与 finish_reason（客户端 ChatCompletionsOracle.firstMessage 只读这两个），
// 上游非 200 时只回状态码、不带上游响应体——那里面可能有账户信息或回显的请求内容。

import type { Settings, Upstream } from "./settings.js";

/** 上游请求体里的一条消息。 */
type ContentBlock = { type: "text"; text: string } | { type: "image_url"; image_url: { url: string } };
interface Message {
  role: "system" | "user";
  content: string | ContentBlock[];
}

/** 由服务端拼好的上游请求体。 */
export interface UpstreamBody {
  model: string;
  messages: Message[];
  temperature?: number;
  max_tokens: number;
  stream: false;
  thinking: { type: "disabled" };
}

const PNG_DATA_URL = /^data:image\/png;base64,[A-Za-z0-9+/]+={0,2}$/;

function sanitizeContent(content: unknown): string | ContentBlock[] | null {
  if (typeof content === "string") return content;
  if (!Array.isArray(content) || content.length === 0) return null;
  const blocks: ContentBlock[] = [];
  for (const block of content) {
    if (typeof block !== "object" || block === null) return null;
    const b = block as Record<string, unknown>;
    if (b.type === "text" && typeof b.text === "string") {
      blocks.push({ type: "text", text: b.text });
    } else if (b.type === "image_url") {
      const image = b.image_url as Record<string, unknown> | undefined;
      const url = typeof image === "object" && image !== null ? image.url : undefined;
      // 只收 data: 内嵌的 PNG，不收远程地址：不让上游替别人去拉任意网址。
      if (typeof url !== "string" || !PNG_DATA_URL.test(url)) return null;
      blocks.push({ type: "image_url", image_url: { url } });
    } else {
      return null;
    }
  }
  return blocks;
}

/**
 * 把客户端发来的 chat 对象按白名单重拼成上游请求体。形状不对返回 null（调用方回 400 bad_request）。
 */
export function buildUpstreamBody(chat: unknown, settings: Settings, model: string): UpstreamBody | null {
  if (typeof chat !== "object" || chat === null || Array.isArray(chat)) return null;
  const c = chat as Record<string, unknown>;
  if (!Array.isArray(c.messages) || c.messages.length === 0) return null;
  const messages: Message[] = [];
  for (const m of c.messages) {
    if (typeof m !== "object" || m === null) return null;
    const msg = m as Record<string, unknown>;
    if (msg.role !== "system" && msg.role !== "user") return null;
    const content = sanitizeContent(msg.content);
    if (content === null) return null;
    messages.push({ role: msg.role, content });
  }

  const body: UpstreamBody = {
    model,
    messages,
    max_tokens: settings.maxTokensCap,
    stream: false,
    thinking: { type: "disabled" },
  };
  if (c.temperature !== undefined) {
    if (typeof c.temperature !== "number" || !Number.isFinite(c.temperature)) return null;
    const [low, high] = settings.temperatureRange;
    body.temperature = Math.min(high, Math.max(low, c.temperature));
  }
  if (c.max_tokens !== undefined) {
    if (typeof c.max_tokens !== "number" || !Number.isInteger(c.max_tokens) || c.max_tokens < 1) return null;
    body.max_tokens = Math.min(c.max_tokens, settings.maxTokensCap);
  }
  return body;
}

/** 调上游的结果。status 是上游 HTTP 状态码（超时或连不上为 0）。 */
export type UpstreamResult =
  | { kind: "ok"; status: number; content: string; finishReason: string | null }
  | { kind: "http_error"; status: number }
  | { kind: "bad_response"; status: number }
  | { kind: "timeout"; status: 0 }
  | { kind: "network"; status: 0 };

export type FetchLike = (input: string, init: RequestInit) => Promise<Response>;

/**
 * 发上游请求并瘦身回应。key 只出现在这里的 Authorization 头里。
 * 超时用 AbortController：到点就中止，回 timeout（调用方回 504）。
 */
export async function callUpstream(
  body: UpstreamBody,
  options: { fetch: FetchLike; apiKey: string; upstream: Upstream; settings: Settings },
): Promise<UpstreamResult> {
  const controller = new AbortController();
  let timedOut = false;
  const timer = setTimeout(() => {
    timedOut = true;
    controller.abort();
  }, options.settings.upstreamTimeoutMs);
  try {
    let response: Response;
    try {
      response = await options.fetch(options.upstream.chatUrl, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${options.apiKey}`,
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify(body),
        signal: controller.signal,
      });
    } catch {
      return timedOut ? { kind: "timeout", status: 0 } : { kind: "network", status: 0 };
    }
    if (response.status !== 200) {
      // 读掉并丢弃上游体，释放连接；内容绝不外传、不记日志。
      await response.body?.cancel().catch(() => undefined);
      return { kind: "http_error", status: response.status };
    }
    let parsed: unknown;
    try {
      parsed = await response.json();
    } catch {
      return timedOut ? { kind: "timeout", status: 0 } : { kind: "bad_response", status: response.status };
    }
    const choice = (parsed as { choices?: unknown[] } | null)?.choices?.[0] as
      | { message?: { content?: unknown }; finish_reason?: unknown }
      | undefined;
    const content = choice?.message?.content;
    if (typeof content !== "string") return { kind: "bad_response", status: response.status };
    const finishReason = typeof choice?.finish_reason === "string" ? choice.finish_reason : null;
    return { kind: "ok", status: response.status, content, finishReason };
  } finally {
    clearTimeout(timer);
  }
}

/** 瘦身后的成功回应体：客户端现有解析（choices[0].message.content 与 finish_reason）照旧可用。 */
export function slimResponse(content: string, finishReason: string | null): string {
  return JSON.stringify({ choices: [{ message: { content }, finish_reason: finishReason }] });
}
