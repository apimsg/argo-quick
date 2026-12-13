#!/bin/sh
# Argo 重启专用：不下载、不重配，只重新拉隧道并打印新链接
# 首次：整段粘进控制台 → 之后存到 /root/argo-restart.sh，随时 sh /root/argo-restart.sh
set -e

[ -x /opt/x/xray ] || { echo "还没装过，先跑 argo-quick.sh"; exit 1; }
[ -x /usr/local/bin/cf ] || { echo "cloudflared 不在，先跑 argo-quick.sh"; exit 1; }

U=$(sed -n 's/.*"id"[ ]*:[ ]*"\([^"]*\)".*/\1/p' /opt/x/c.json | head -1)
P=$(sed -n 's/.*"path"[ ]*:[ ]*"\([^"]*\)".*/\1/p' /opt/x/c.json | head -1)
[ -n "$U" ] && [ -n "$P" ] || { echo "解析 /opt/x/c.json 失败"; exit 1; }
echo "复用 UUID=$U  路径=$P"

if pidof xray >/dev/null 2>&1; then
  echo "xray 已在运行"
else
  nohup /opt/x/xray run -c /opt/x/c.json >/var/log/x.log 2>&1 &
  sleep 2
  echo "xray 已启动"
fi

[ -n "$(pidof cf)" ] && kill $(pidof cf) 2>/dev/null || true
sleep 1
: >/var/log/cf.log
nohup /usr/local/bin/cf tunnel --no-autoupdate --protocol http2 --url http://127.0.0.1:10000 >/var/log/cf.log 2>&1 &
echo "等新域名..."

H=""; i=0
while [ $i -lt 45 ]; do
  H=$(grep -o '[a-z0-9-]*\.trycloudflare\.com' /var/log/cf.log 2>/dev/null | head -1)
  [ -n "$H" ] && break
  sleep 2; i=$((i+1))
done
[ -n "$H" ] || { echo "没抓到域名："; tail -20 /var/log/cf.log; exit 1; }

LINK="vless://$U@$H:443?encryption=none&security=tls&sni=$H&fp=chrome&alpn=http%2F1.1&type=ws&host=$H&path=$(echo $P | sed 's#/#%2F#g')#Argo-WS"
echo "$LINK" >/root/argo-link.txt
echo
echo "================ 新链接 ================"
echo "$LINK"
echo "========================================"
echo "旧域名已失效，客户端必须换成上面这条"
