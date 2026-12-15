#!/bin/sh
# Argo(VLESS+WS+TLS) 一键版 —— 面板 Web 控制台/VNC 直接整段粘贴
# 无需任何入站端口，客户端连 https://<随机>.trycloudflare.com:443
set -e

# ---- 1. 架构 ----
case "$(uname -m)" in
  x86_64|amd64) XA="64";         CA="amd64" ;;
  aarch64|arm64) XA="arm64-v8a"; CA="arm64" ;;
  armv7l) XA="arm32-v7a";        CA="arm" ;;
  *) echo "不支持的架构: $(uname -m)"; exit 1 ;;
esac
echo "[1/5] 架构 $(uname -m) -> xray/$XA cloudflared/$CA"

# ---- 2. 依赖 ----
command -v unzip >/dev/null 2>&1 || {
  if command -v apt-get >/dev/null 2>&1; then apt-get update -qq && apt-get install -y -qq unzip curl;
  elif command -v apk >/dev/null 2>&1; then apk add --no-cache unzip curl;
  elif command -v dnf >/dev/null 2>&1; then dnf install -y -q unzip curl; fi
}
echo "[2/5] 依赖就绪"

# ---- 3. 下载（GitHub 直连失败自动走镜像）----
get() {
  for p in "" "https://ghfast.top/" "https://gh-proxy.com/" "https://ghproxy.net/"; do
    curl -fsSL --retry 2 --max-time 180 "$p$1" -o "$2" && return 0
    echo "  镜像失败: ${p:-直连}"
  done
  return 1
}
mkdir -p /opt/x
[ -x /opt/x/xray ] || {
  get "https://github.com/XTLS/Xray-core/releases/download/v24.9.30/Xray-linux-$XA.zip" /tmp/x.zip || { echo "Xray 下载失败"; exit 1; }
  unzip -oq /tmp/x.zip -d /opt/x && chmod +x /opt/x/xray && rm -f /tmp/x.zip
}
[ -x /usr/local/bin/cf ] || {
  get "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$CA" /usr/local/bin/cf || { echo "cloudflared 下载失败"; exit 1; }
  chmod +x /usr/local/bin/cf
}
echo "[3/5] 二进制就绪: $(/opt/x/xray version 2>/dev/null | head -1) / $(/usr/local/bin/cf --version 2>/dev/null)"

# ---- 4. 配置 ----
U=$(cat /proc/sys/kernel/random/uuid | tr -d '\n')
P="/ws$(head -c4 /dev/urandom | od -An -tx1 | tr -d ' \n')"
cat >/opt/x/c.json <<EOF
{"log":{"loglevel":"warning"},"inbounds":[{"listen":"127.0.0.1","port":10000,"protocol":"vless","settings":{"clients":[{"id":"$U"}],"decryption":"none"},"streamSettings":{"network":"ws","wsSettings":{"path":"$P"}}}],"outbounds":[{"protocol":"freedom"}]}
EOF
/opt/x/xray run -test -c /opt/x/c.json >/dev/null 2>&1 || { echo "配置校验失败"; /opt/x/xray run -test -c /opt/x/c.json; exit 1; }
[ -n "$(pidof xray)" ] && kill $(pidof xray) 2>/dev/null || true
[ -n "$(pidof cf)" ] && kill $(pidof cf) 2>/dev/null || true
sleep 1
nohup /opt/x/xray run -c /opt/x/c.json >/var/log/x.log 2>&1 &
echo "[4/5] 服务已起，等隧道分配域名..."

# ---- 5. 出链接（429 限流自动重试）----
H=""; tries=0
while [ $tries -lt 6 ]; do
  tries=$((tries+1))
  : >/var/log/cf.log
  nohup /usr/local/bin/cf tunnel --no-autoupdate --protocol http2 --url http://127.0.0.1:10000 >/var/log/cf.log 2>&1 &
  CF_PID=$!
  i=0
  while [ $i -lt 20 ]; do
    H=$(grep -o '[a-z0-9-]*\.trycloudflare\.com' /var/log/cf.log 2>/dev/null | head -1)
    [ -n "$H" ] && break
    kill -0 "$CF_PID" 2>/dev/null || break
    sleep 2; i=$((i+1))
  done
  [ -n "$H" ] && break
  if grep -q 'status 429' /var/log/cf.log 2>/dev/null; then
    echo "  第 $tries 次：Cloudflare 临时隧道限流 429"
  else
    echo "  第 $tries 次失败：$(tail -2 /var/log/cf.log | tr '\n' ' ')"
  fi
  kill "$CF_PID" 2>/dev/null || true
  if [ $tries -lt 6 ]; then
    echo "  等 20s 重试..."
    sleep 20
  fi
done
[ -n "$H" ] || { echo "6 次都没抓到域名，最后日志:"; tail -20 /var/log/cf.log; exit 1; }

LINK="vless://$U@$H:443?encryption=none&security=tls&sni=$H&fp=chrome&alpn=http%2F1.1&type=ws&host=$H&path=$(echo $P | sed 's#/#%2F#g')#Argo-WS"
echo "$LINK" >/root/argo-link.txt
echo "[5/5] 完成"
echo
echo "================ 节点链接 ================"
echo "$LINK"
echo "=========================================="
echo "地址 $H / 端口 443 / UUID $U / 路径 $P"
echo "已存 /root/argo-link.txt"
