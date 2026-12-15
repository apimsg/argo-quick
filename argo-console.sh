#!/bin/sh
# 只有 Web 控制台、没有任何入站端口时，用「ttyd + Cloudflare Quick Tunnel」
# 开一个浏览器里的 root 终端。
# 用法：整段粘贴进面板控制台执行。不占入站端口、不需要域名、不碰已有 Argo 代理进程。
set -e

case "$(uname -m)" in
  x86_64|amd64)  TTYD="ttyd.x86_64";  CF="cloudflared-linux-amd64" ;;
  aarch64|arm64) TTYD="ttyd.aarch64"; CF="cloudflared-linux-arm64" ;;
  armv7l)        TTYD="ttyd.armhf";   CF="cloudflared-linux-arm" ;;
  *) echo "不支持的架构: $(uname -m)"; exit 1 ;;
esac
echo "[1/4] 架构 $(uname -m) -> ttyd/$TTYD"

get() {
  for p in "" "https://ghfast.top/" "https://gh-proxy.com/" "https://ghproxy.net/"; do
    curl -fsSL --retry 2 --max-time 180 "$p$1" -o "$2" && return 0
    echo "  镜像失败: ${p:-直连}"
  done
  return 1
}

mkdir -p /opt/webterm
cd /opt/webterm

if [ ! -x ./ttyd ]; then
  echo "[2/4] 下载 ttyd"
  get "https://github.com/tsl0922/ttyd/releases/latest/download/$TTYD" ./ttyd || { echo "ttyd 下载失败"; exit 1; }
  chmod +x ./ttyd
else
  echo "[2/4] ttyd 已存在"
fi

if [ -x /usr/local/bin/cf ]; then
  CFBIN=/usr/local/bin/cf
elif [ -x ./cloudflared ]; then
  CFBIN=./cloudflared
else
  echo "[3/4] 下载 cloudflared"
  get "https://github.com/cloudflare/cloudflared/releases/latest/download/$CF" ./cloudflared || { echo "cloudflared 下载失败"; exit 1; }
  chmod +x ./cloudflared
  CFBIN=./cloudflared
fi
echo "[3/4] cloudflared: $CFBIN"

# 只清掉本脚本上次起的进程（按 pid 文件），绝不动已有的 Argo 代理
[ -f /run/webterm-ttyd.pid ] && kill "$(cat /run/webterm-ttyd.pid)" 2>/dev/null || true
[ -f /run/webterm-cf.pid ] && kill "$(cat /run/webterm-cf.pid)" 2>/dev/null || true
sleep 1

PASS=$(head -c 16 /dev/urandom | base64 2>/dev/null | tr -d '/+=\n' | cut -c1-12 || true)
[ -n "$PASS" ] || PASS=$(cat /proc/sys/kernel/random/uuid 2>/dev/null | tr -d '-' | cut -c1-12 || true)
[ -n "$PASS" ] || PASS="wt$(date +%s | tail -c 7)"
SH=/bin/bash
[ -x "$SH" ] || SH=/bin/sh

echo "[4/4] 启动 ttyd(:17681) 与 Cloudflare 隧道..."
nohup ./ttyd -W -p 17681 -i 127.0.0.1 -c "admin:$PASS" "$SH" >/var/log/webterm.log 2>&1 &
echo $! > /run/webterm-ttyd.pid
sleep 1
: > /var/log/webterm-cf.log
nohup "$CFBIN" tunnel --no-autoupdate --protocol http2 --url http://127.0.0.1:17681 >/var/log/webterm-cf.log 2>&1 &
echo $! > /run/webterm-cf.pid

H=""; i=0
while [ $i -lt 45 ]; do
  if grep -q 'status 429' /var/log/webterm-cf.log 2>/dev/null; then
    echo "Cloudflare 临时隧道被限流(429)。等 1~2 分钟重跑本脚本，或改用 named tunnel。"
    exit 1
  fi
  H=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' /var/log/webterm-cf.log 2>/dev/null | head -1)
  [ -n "$H" ] && break
  sleep 2; i=$((i+1))
done
if [ -z "$H" ]; then
  echo "没抓到隧道域名，日志："
  tail -20 /var/log/webterm-cf.log
  tail -5 /var/log/webterm.log
  exit 1
fi

cat >/root/webterm.txt <<EOF
URL=$H
USER=admin
PASS=$PASS
EOF

echo
echo "============== 浏览器终端 =============="
echo "地址: $H"
echo "用户: admin"
echo "密码: $PASS"
echo "已存: /root/webterm.txt"
echo "========================================"
echo "浏览器打开地址，输入用户名密码，就是 root 终端。"
echo "关闭：kill \$(cat /run/webterm-ttyd.pid) \$(cat /run/webterm-cf.pid)"
