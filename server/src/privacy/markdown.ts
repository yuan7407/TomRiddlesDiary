// markdown.ts — 极简 Markdown → HTML（只给隐私政策页与支持页用）
//
// 所属：server/ 核心 · 公开页面。纯字符串处理。
// 为什么自己写：只要标题、段落、无序列表、粗体、链接、行内代码这几样，
// 引一个 Markdown 包会让持有 key 的进程多一串依赖。
// 安全：先对全部文字做 HTML 转义，再识别这几种标记；链接只允许 http(s) 与 mailto，
// 其它（如 javascript:）原样当文字输出。所以即使原文里混进 HTML 也不会被执行。

export function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

const SAFE_LINK = /^(https?:\/\/|mailto:)/i;

/** 行内标记：`代码`、**粗体**、[文字](链接)。输入是未转义的原文。 */
export function renderInline(raw: string): string {
  // 先把行内代码抠出来占位，避免里面的 * 和 [ 被当成标记。
  const codes: string[] = [];
  let text = raw.replace(/`([^`]+)`/g, (_m, code: string) => {
    codes.push(`<code>${escapeHtml(code)}</code>`);
    return `\u0000${codes.length - 1}\u0000`;
  });
  text = escapeHtml(text);
  text = text.replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>");
  text = text.replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (match, label: string, href: string) => {
    // href 已被转义过；还原 &amp; 后检查协议，再整体转义回属性值。
    const decoded = href.replace(/&amp;/g, "&");
    if (!SAFE_LINK.test(decoded)) return match;
    return `<a href="${escapeHtml(decoded)}">${label}</a>`;
  });
  return text.replace(/\u0000(\d+)\u0000/g, (_m, i: string) => codes[Number(i)] ?? "");
}

/** 块级：# 标题（1–4 级）、- 或 * 开头的无序列表、空行分隔的段落。 */
export function renderMarkdown(source: string): string {
  const lines = source.replace(/\r\n?/g, "\n").split("\n");
  const out: string[] = [];
  let paragraph: string[] = [];
  let list: string[] = [];

  const flushParagraph = () => {
    if (paragraph.length) out.push(`<p>${renderInline(paragraph.join(" "))}</p>`);
    paragraph = [];
  };
  const flushList = () => {
    if (list.length) out.push(`<ul>${list.map((item) => `<li>${renderInline(item)}</li>`).join("")}</ul>`);
    list = [];
  };

  for (const line of lines) {
    const heading = line.match(/^(#{1,4})\s+(.*)$/);
    const item = line.match(/^\s*[-*]\s+(.*)$/);
    if (heading) {
      flushParagraph();
      flushList();
      const level = heading[1]!.length;
      out.push(`<h${level}>${renderInline(heading[2]!.trim())}</h${level}>`);
    } else if (item) {
      flushParagraph();
      list.push(item[1]!.trim());
    } else if (line.trim() === "") {
      flushParagraph();
      flushList();
    } else {
      flushList();
      paragraph.push(line.trim());
    }
  }
  flushParagraph();
  flushList();
  return out.join("\n");
}
