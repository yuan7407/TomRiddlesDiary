// embed-privacy.mjs — 构建时把隐私政策原文写进 src/generated/privacy-text.ts
//
// 所属：server/ 构建脚本（Node 运行，不进任何运行时）。
// 为什么在构建时嵌入：Workers 没有文件系统，上海那份也只部署 dist/；把原文编进代码，
// 两处都不需要在运行时读文件。生成文件被 server/.gitignore 挡住，不提交——政策正文只有一份，在 docs/。
// 来源：默认读仓库根 docs/privacy-policy.md 与 docs/privacy-policy.en.md
// （政策正文由另一个运行写），可用环境变量 PRIVACY_ZH、PRIVACY_EN 指向别的文件。
// 缺文件不报错退出（单元测试不依赖政策原文），而是写入 null 并打醒目警告：
// 这时 /privacy 回 404 privacy_not_published，部署步骤把「/privacy 返回 200」当必过检查，所以不会静默上线。
// 顺带写 src/generated/build-info.ts：这一版的构建时间。临时放行开关的「截止时间离构建超过 bypassMaxDays 天
// 就按关闭处理」按它判定（见 src/config.ts）——它在产物里固定不变，所以进程重启或 Workers isolate 重建
// 都不会让一个写得过远的截止时间日后自动变成开着。放在这个脚本里，是因为 build / typecheck / deploy:worker
// 本来就先跑它，不必再加一个构建步骤。

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const serverDir = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const repoDir = resolve(serverDir, "..");
const sources = {
  zh: process.env.PRIVACY_ZH || resolve(repoDir, "docs/privacy-policy.md"),
  en: process.env.PRIVACY_EN || resolve(repoDir, "docs/privacy-policy.en.md"),
};

const texts = {};
for (const [lang, path] of Object.entries(sources)) {
  if (existsSync(path)) {
    texts[lang] = readFileSync(path, "utf8");
    console.log(`[embed-privacy] ${lang}: 已嵌入 ${path}`);
  } else {
    texts[lang] = null;
    console.warn(`\n[embed-privacy] ⚠️  警告：找不到隐私政策原文（${lang}）：${path}`);
    console.warn("[embed-privacy] ⚠️  /privacy 将回 404 privacy_not_published。上线前必须提供原文。\n");
  }
}

const out = resolve(serverDir, "src/generated/privacy-text.ts");
mkdirSync(dirname(out), { recursive: true });
writeFileSync(
  out,
  [
    "// privacy-text.ts — 由 scripts/embed-privacy.mjs 在构建时生成，不要手改，不提交（server/.gitignore）。",
    "// 内容是 docs/ 下隐私政策原文；null 表示构建时没有拿到原文，/privacy 会回 404。",
    `export const PRIVACY_ZH: string | null = ${JSON.stringify(texts.zh)};`,
    `export const PRIVACY_EN: string | null = ${JSON.stringify(texts.en)};`,
    "",
  ].join("\n"),
);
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
