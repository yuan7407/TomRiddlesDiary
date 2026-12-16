// embed-privacy.mjs — 构建时把隐私政策与支持页原文写进 src/generated/
//
// 所属：server/ 构建脚本（Node 运行，不进任何运行时）。
// 为什么在构建时嵌入：Workers 没有文件系统，上海那份也只部署 dist/；把原文编进代码，
// 两处都不需要在运行时读文件。生成文件被 server/.gitignore 挡住，不提交——正文只有一份，在 docs/。
// 来源：默认读仓库根 docs/privacy-policy.md、docs/privacy-policy.en.md（→ privacy-text.ts）
// 与 docs/support.md、docs/support.en.md（→ support-text.ts，2026-12-17 加 /support）；
// 可用环境变量 PRIVACY_ZH、PRIVACY_EN、SUPPORT_ZH、SUPPORT_EN 指向别的文件。
// 缺文件不报错退出（单元测试不依赖原文），而是写入 null 并打醒目警告：
// 这时对应页面回 404（privacy_not_published / support_not_published），部署步骤把「/privacy、/support 返回 200」
// 当必过检查，所以不会静默上线。脚本名沿用 embed-privacy：package.json 的几条命令都引用它。
// 顺带写 src/generated/build-info.ts：这一版的构建时间。临时放行开关的「截止时间离构建超过 bypassMaxDays 天
// 就按关闭处理」按它判定（见 src/config.ts）——它在产物里固定不变，所以进程重启或 Workers isolate 重建
// 都不会让一个写得过远的截止时间日后自动变成开着。放在这个脚本里，是因为 build / typecheck / deploy:worker
// 本来就先跑它，不必再加一个构建步骤。
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const serverDir = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const repoDir = resolve(serverDir, "..");
const pages = [
  {
    name: "隐私政策",
    file: "privacy-text.ts",
    constant: "PRIVACY",
    route: "/privacy",
    error: "privacy_not_published",
    zh: process.env.PRIVACY_ZH || resolve(repoDir, "docs/privacy-policy.md"),
    en: process.env.PRIVACY_EN || resolve(repoDir, "docs/privacy-policy.en.md"),
  },
  {
    name: "支持页",
    file: "support-text.ts",
    constant: "SUPPORT",
    route: "/support",
    error: "support_not_published",
    zh: process.env.SUPPORT_ZH || resolve(repoDir, "docs/support.md"),
    en: process.env.SUPPORT_EN || resolve(repoDir, "docs/support.en.md"),
  },
];
mkdirSync(resolve(serverDir, "src/generated"), { recursive: true });
for (const page of pages) {
  const texts = {};
  for (const lang of ["zh", "en"]) {
    const path = page[lang];
    if (existsSync(path)) {
      texts[lang] = readFileSync(path, "utf8");
      console.log(`[embed-privacy] ${page.name} ${lang}: 已嵌入 ${path}`);
    } else {
      texts[lang] = null;
      console.warn(`\n[embed-privacy] ⚠  警告：找不到${page.name}原文（${lang}）：${path}`);
      console.warn(`[embed-privacy] ⚠  ${page.route} 将回 404 ${page.error}。上线前必须提供原文。\n`);
    }
  }
  writeFileSync(
    resolve(serverDir, "src/generated", page.file),
    [
      `// ${page.file} — 由 scripts/embed-privacy.mjs 在构建时生成，不要手改，不提交（server/.gitignore）。`,
      `// 内容是 docs/ 下${page.name}原文；null 表示构建时没有拿到原文，${page.route} 会回 404。`,
      `export const ${page.constant}_ZH: string | null = ${JSON.stringify(texts.zh)};`,
      `export const ${page.constant}_EN: string | null = ${JSON.stringify(texts.en)};`,
      "",
    ].join("\n"),
  );
}
const builtAt = Date.now();
writeFileSync(
  resolve(serverDir, "src/generated/build-info.ts"),
  [
    "// build-info.ts — 由 scripts/embed-privacy.mjs 在构建时生成，不要手改，不提交（server/.gitignore）。",
    `// 构建时间 ${new Date(builtAt).toISOString()}。临时放行开关的 14 天护栏按它判定（src/config.ts）。`,
    `export const BUILT_AT_MS: number = ${builtAt};`,
    "",
  ].join("\n"),
);
console.log(`[embed-privacy] 构建时间：${new Date(builtAt).toISOString()}`);
