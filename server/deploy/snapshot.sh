#!/usr/bin/env bash
# snapshot.sh — 上海服务器的只读快照（部署前后各跑一次，diff 证明没碰别的项目）
#
# 所属：server/deploy。在本机这样用（脚本经 stdin 送到服务器执行，服务器上不留文件）：
#   ssh -i ~/.ssh/id_ed25519_tencent root@121.5.173.241 'bash -s' < server/deploy/snapshot.sh > before.txt
# 只做读取：列目录、对其它项目目录的「文件元数据」算哈希（不读文件内容）、看进程/端口/cron/包/用户/服务列表。
# 为什么对每个目录给两个哈希：
# - meta：含大小与修改时间。其它项目在运行中自己写日志，这个值本来就会变；
# - struct：只含类型、权限、属主、路径。部署如果在别人目录里新建/删除/改权限了文件，这个值才会变。
# 所以 diff 里 struct 不变、只有 meta 变，说明是那个项目自己在写，不是我们动的。
# 为什么进程只打命令行的哈希：别的项目的命令行里可能带参数或令牌，快照文件落在本机，不该把它们抄下来。

set -u
export LC_ALL=C

section() { printf '\n=== %s ===\n' "$1"; }

section "host"
hostname
uname -r

section "top-level listings"
ls -la --time-style=full-iso /opt /home /root/outbox_withdrawn 2>&1

for dir in /opt/pangan_quant /opt/trading_instinct /home/ubuntu /home/lighthouse /root/outbox_withdrawn; do
  section "tree $dir"
  if [ -e "$dir" ]; then
    printf 'entries: %s\n' "$(find "$dir" -xdev 2>/dev/null | wc -l)"
    printf 'struct-sha256: %s\n' "$(find "$dir" -xdev -printf '%y %m %u %g %p\n' 2>/dev/null | sort | sha256sum | cut -d' ' -f1)"
    printf 'meta-sha256: %s\n' "$(find "$dir" -xdev -printf '%y %m %u %g %s %T@ %p\n' 2>/dev/null | sort | sha256sum | cut -d' ' -f1)"
  else
    echo "absent"
  fi
done

section "pangan-quant.service"
systemctl is-active pangan-quant.service 2>&1
printf 'unit-sha256: %s\n' "$(systemctl cat pangan-quant.service 2>/dev/null | sha256sum | cut -d' ' -f1)"

section "other project processes (user pid start comm args-sha256)"
ps -eo pid=,args= | grep -E 'pangan|trading' | grep -v grep | while read -r pid args; do
  printf '%s %s %s %s\n' \
    "$(ps -o user= -p "$pid" 2>/dev/null)" "$pid" \
    "$(ps -o lstart= -p "$pid" 2>/dev/null | tr -s ' ' '_')" \
    "$(printf '%s' "$args" | sha256sum | cut -c1-16)"
done

section "cron"
printf 'root-crontab-sha256: %s\n' "$(crontab -l 2>/dev/null | sha256sum | cut -d' ' -f1)"
sha256sum /etc/cron.d/* 2>/dev/null

section "listening tcp"
ss -tlnp

section "packages"
printf 'dpkg-sha256: %s\n' "$(dpkg-query -W 2>/dev/null | sha256sum | cut -d' ' -f1)"
printf 'snap-sha256: %s\n' "$(snap list 2>/dev/null | sha256sum | cut -d' ' -f1)"
printf 'node: %s\n' "$(/usr/bin/node -v 2>&1)"

section "users (name:uid)"
getent passwd | cut -d: -f1,3

section "systemd units in /etc/systemd/system"
printf 'listing-sha256: %s\n' "$(ls /etc/systemd/system | sha256sum | cut -d' ' -f1)"
ls /etc/systemd/system

section "this service"
ls -la --time-style=full-iso /opt/tomriddlesdiary 2>&1
ls -la --time-style=full-iso /opt/tomriddlesdiary/app /opt/tomriddlesdiary/etc /opt/tomriddlesdiary/var 2>&1
systemctl is-active tomriddlesdiary-backend.service 2>&1
id tomriddlesdiary 2>&1
