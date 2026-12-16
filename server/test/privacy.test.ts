// privacy.test.ts — 公开页面（隐私政策 /privacy、支持页 /support）：Markdown 渲染安全、语言选择、缺原文 404
//
// 所属：server/test。不依赖 docs/ 里的真实原文，用注入的测试文本。

import assert from "node:assert/strict";
import { test } from "node:test";
import { renderInline, renderMarkdown } from "../src/privacy/markdown.js";
import { choosePageLanguage } from "../src/privacy/page.js";
import { BASE, testApp } from "./helpers.js";

test("Markdown：标题、段落、列表、粗体、链接、行内代码", () => {
  const html = renderMarkdown("# 标题\n\n第一段\n续行\n\n- 一\n- **二**\n\n见 [链接](https://example.com/a?b=1&c=2) 与 `code`");
  assert.equal(
    html,
    [
      "<h1>标题</h1>",
      "<p>第一段 续行</p>",
      "<ul><li>一</li><li><strong>二</strong></li></ul>",
      '<p>见 <a href="https://example.com/a?b=1&amp;c=2">链接</a> 与 <code>code</code></p>',
    ].join("\n"),
  );
});

test("Markdown：HTML 一律转义，javascript: 链接不生成", () => {
  const html = renderMarkdown('<script>alert(1)</script>\n\n[点我](javascript:alert(1)) <img src=x onerror="y">');
  assert.ok(!html.includes("<script>"));
  assert.ok(!html.includes("<img"));
  assert.ok(!html.includes('href="javascript'));
  assert.equal(renderInline("`<b>`"), "<code>&lt;b&gt;</code>");
});

test("语言：?lang=en 或 Accept-Language 以 en 开头 → 英文，否则中文", () => {
  assert.equal(choosePageLanguage(new URL(`${BASE}/privacy?lang=en`), "zh-CN"), "en");
  assert.equal(choosePageLanguage(new URL(`${BASE}/privacy?lang=zh`), "en-US"), "zh");
  assert.equal(choosePageLanguage(new URL(`${BASE}/privacy`), "en-US,en;q=0.9"), "en");
  assert.equal(choosePageLanguage(new URL(`${BASE}/privacy`), "zh-Hans-CN"), "zh");
  assert.equal(choosePageLanguage(new URL(`${BASE}/privacy`), null), "zh");
});

test("GET /privacy：中英文各回 200 text/html；缺原文 → 404 privacy_not_published", async () => {
  const { handle } = testApp({ privacy: { zh: "# 隐私政策\n\n只转发不保存。", en: "# Privacy Policy\n\nWe forward, never store." } });
  const zh = await handle(new Request(`${BASE}/privacy`));
  assert.equal(zh.status, 200);
  assert.equal(zh.headers.get("Content-Type"), "text/html; charset=utf-8");
  const zhText = await zh.text();
  assert.ok(zhText.includes("<h1>隐私政策</h1>"));
  assert.ok(zhText.includes('lang="zh-Hans"'));
  const en = await handle(new Request(`${BASE}/privacy?lang=en`));
  assert.equal(en.status, 200);
  assert.ok((await en.text()).includes("<h1>Privacy Policy</h1>"));
  const enByHeader = await handle(new Request(`${BASE}/privacy`, { headers: { "Accept-Language": "en-GB" } }));
  assert.ok((await enByHeader.text()).includes("We forward, never store."));

  const missing = testApp({ privacy: { zh: null, en: null } });
  const res = await missing.handle(new Request(`${BASE}/privacy`));
  assert.equal(res.status, 404);
  assert.deepEqual(await res.json(), { error: "privacy_not_published" });

  const onlyZh = testApp({ privacy: { zh: "中文", en: null } });
  assert.equal((await onlyZh.handle(new Request(`${BASE}/privacy?lang=en`))).status, 404);
});

test("GET /support：中英文各回 200 text/html；缺原文 → 404 support_not_published；只收 GET/HEAD", async () => {
  const { handle } = testApp({ support: { zh: "# 支持\n\n邮箱：[a@example.com](mailto:a@example.com)", en: "# Support\n\nEmail us." } });
  const zh = await handle(new Request(`${BASE}/support?lang=zh`, { headers: { "Accept-Language": "en-US" } }));
  assert.equal(zh.status, 200);
  assert.equal(zh.headers.get("Content-Type"), "text/html; charset=utf-8");
  const zhText = await zh.text();
  assert.ok(zhText.includes("<h1>支持</h1>"));
  assert.ok(zhText.includes('<a href="mailto:a@example.com">'));
  assert.ok(zhText.includes("<title>Tom Riddle&#39;s Diary — 支持</title>"));
  const en = await handle(new Request(`${BASE}/support?lang=en`));
  assert.ok((await en.text()).includes("<h1>Support</h1>"));
  assert.equal((await handle(new Request(`${BASE}/support`, { method: "POST" }))).status, 405);
  const missing = testApp();
  const res = await missing.handle(new Request(`${BASE}/support`));
  assert.equal(res.status, 404);
  assert.deepEqual(await res.json(), { error: "support_not_published" });
});
