// page.ts — 隐私政策页：选语言、套 HTML 外壳
//
// 所属：server/ 核心 · 隐私政策页。政策原文由构建时生成的 src/generated/privacy-text.ts 提供，
// 经入口文件注入，这里不直接 import 生成文件——单元测试因此不依赖真实政策原文。
// 为什么语言规则这么简单：?lang=en 或 Accept-Language 以 en 开头 → 英文，其余 → 中文。
// App Store Connect 里填的是同一个网址，审核员浏览器多为英文，会自动看到英文版。

import { escapeHtml, renderMarkdown } from "./markdown.js";

export interface PrivacyTexts {
  readonly zh: string | null;
  readonly en: string | null;
}

export type PrivacyLanguage = "zh" | "en";

/** 按查询参数与 Accept-Language 选语言。 */
export function choosePrivacyLanguage(url: URL, acceptLanguage: string | null): PrivacyLanguage {
  const lang = url.searchParams.get("lang");
  if (lang === "en") return "en";
  if (lang === "zh") return "zh";
  return (acceptLanguage ?? "").trim().toLowerCase().startsWith("en") ? "en" : "zh";
}

/** 渲染整页 HTML；该语言没有原文返回 null（调用方回 404 privacy_not_published）。 */
export function renderPrivacyPage(texts: PrivacyTexts, language: PrivacyLanguage): string | null {
  const source = language === "en" ? texts.en : texts.zh;
  if (source === null) return null;
  const title = language === "en" ? "Tom Riddle's Diary — Privacy Policy" : "Tom Riddle's Diary — 隐私政策";
  const htmlLang = language === "en" ? "en" : "zh-Hans";
  return `<!doctype html>
<html lang="${htmlLang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(title)}</title>
<style>
body{max-width:42rem;margin:2rem auto;padding:0 1.25rem;font:16px/1.7 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;color:#2b2118;background:#f7f1e3}
h1,h2,h3,h4{line-height:1.3}a{color:#6b3e1f}code{background:#efe6d2;padding:0 .25em;border-radius:3px}
</style>
</head>
<body>
${renderMarkdown(source)}
</body>
</html>
`;
}
