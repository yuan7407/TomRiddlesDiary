#!/usr/bin/env bash
# put-key.sh — 由你本人在本机运行：把 DeepSeek API key 写进上海服务器的环境文件
#
# 所属：server/deploy。用法：bash server/deploy/put-key.sh
# 前提：部署命令 S1–S3 已执行（用户 tomriddlesdiary 与 /opt/tomriddlesdiary/etc/backend.env 已存在）。
# 为什么这样写：
# - read -rs：粘贴时不显示，也不进 shell 历史。
# - key 经 ssh 的标准输入送过去，不出现在任何命令行参数里（ps 看不到），本机与服务器都不落临时文件。
# - 服务器上：先把环境文件里除 DEEPSEEK_API_KEY 以外的行读进内存，再连同新 key 一起用
#   install -m 600 -o tomriddlesdiary -g tomriddlesdiary 整体写回——权限与属主一步到位，旧 key 行被替换。
# - 脚本不打印 key，也不回显服务器上的文件内容。写完不自动重启服务，提示你手动重启。
# 环境变量可覆盖：SSH_KEY（默认 ~/.ssh/id_ed25519_tencent）、TARGET（默认 root@121.5.173.241）。

set -euo pipefail

SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519_tencent}"
TARGET="${TARGET:-root@121.5.173.241}"

read -rs -p "粘贴给后端用的 DeepSeek API key（不会显示），回车结束: " DEEPSEEK_KEY
echo
if [ -z "$DEEPSEEK_KEY" ]; then
  echo "没有输入，什么也没写。" >&2
  exit 1
fi
case "$DEEPSEEK_KEY" in
  *[[:space:]]*) echo "key 里有空白字符，看起来不对，什么也没写。" >&2; exit 1 ;;
esac

# 远端脚本用单引号包住，本机不做任何展开；key 只经标准输入的第一行传过去。
printf '%s\n' "$DEEPSEEK_KEY" | ssh -T -i "$SSH_KEY" "$TARGET" '
  set -euo pipefail
  IFS= read -r KEY
  FILE=/opt/tomriddlesdiary/etc/backend.env
  test -f "$FILE" || { echo "找不到 $FILE，请先执行部署命令 S1–S3。" >&2; exit 1; }
  REST="$(grep -v "^DEEPSEEK_API_KEY=" "$FILE" || true)"
  { printf "%s\n" "$REST"; printf "DEEPSEEK_API_KEY=%s\n" "$KEY"; } \
    | install -m 600 -o tomriddlesdiary -g tomriddlesdiary /dev/stdin "$FILE"
  unset KEY REST
  stat -c "已写入 %n（权限 %a，属主 %U:%G）" "$FILE"
'
unset DEEPSEEK_KEY
echo "完成。服务若已在运行，执行下面这行让新 key 生效："
echo "  ssh -i $SSH_KEY $TARGET 'systemctl restart tomriddlesdiary-backend'"
