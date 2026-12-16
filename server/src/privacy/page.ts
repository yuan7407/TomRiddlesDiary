// page.ts — 对外的两张静态页（隐私政策 /privacy、支持页 /support）：选语言、套 HTML 外壳
//
// 所属：server/ 核心 · 公开页面。原文由构建时生成的 src/generated/ 下两个文件提供
// （scripts/embed-privacy.mjs 从 docs/ 嵌入），经入口文件注入，这里不直接 import 生成文件——
// 单元测试因此不依赖真实原文。
// 为什么语言规则这么简单：?lang=en / ?lang=zh 优先；没带时 Accept-Language 以 en 开头 → 英文，其余 → 中文。
// App 和 App Store Connect 都带着 ?lang= 打开（App 按自己的界面语言选，ASC 每个本地化填自己那一种），
// 不靠浏览器的语言猜；裸网址才走 Accept-Language。
// 为什么支持页和隐私政策共用这一份外壳（2026-12-17 加 /support）：两页都是「一份 Markdown 原文、中英两版」，
// 样式、转义规则、缺原文就 404 的规矩都该一样，分两份会慢慢走样。
import { escapeHtml, renderMarkdown } from "./markdown.js";

/** 一张页面的中英两份原文。null = 构建时没拿到这一种，对应语言回 404。 */
export interface PageTexts {
  readonly zh: string | null;
  readonly en: string | null;
}

export type PageLanguage = "zh" | "en";

/** 按查询参数与 Accept-Language 选语言。 */
export function choosePageLanguage(url: URL, acceptLanguage: string | null): PageLanguage {
  const lang = url.searchParams.get("lang");
  if (lang === "en") return "en";
  if (lang === "zh") return "zh";
  return (acceptLanguage ?? "").trim().toLowerCase().startsWith("en") ? "en" : "zh";
}

/** 隐私政策整页 HTML；该语言没有原文返回 null（调用方回 404 privacy_not_published）。 */
export function renderPrivacyPage(texts: PageTexts, language: PageLanguage): string | null {
  return renderPage(texts, language, { zh: "Tom Riddle's Diary — 隐私政策", en: "Tom Riddle's Diary — Privacy Policy" });
}

/** 支持页整页 HTML；该语言没有原文返回 null（调用方回 404 support_not_published）。 */
export function renderSupportPage(texts: PageTexts, language: PageLanguage): string | null {
  return renderPage(texts, language, { zh: "Tom Riddle's Diary — 支持", en: "Tom Riddle's Diary — Support" });
}

function renderPage(texts: PageTexts, language: PageLanguage, titles: Record<PageLanguage, string>): string | null {
  const source = language === "en" ? texts.en : texts.zh;
  if (source === null) return null;
  const title = titles[language];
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
