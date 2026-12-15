# Argo VLESS-WS 一键部署

> 给**没有任何可用入站端口**的机器跑一个能用的代理节点。
> 端口转发配额用完了、纯 NAT 机器、机房封了所有入站 —— 这些情况都能用。

```
不开端口 · 不需要域名 · 不需要证书 · 一条脚本跑完
```

---

## 原理

`cloudflared` 从机器**主动往外**连 Cloudflare 边缘，建立一个出站隧道。公网入口是 Cloudflare 分配的 `xxx.trycloudflare.com`，不在你的机器上。

```mermaid
flowchart LR
    C[客户端] -->|TLS 1.3 :443| CF[Cloudflare 边缘]
    CF -->|出站隧道| T[cloudflared]
    T -->|HTTP/WS| X[xray 127.0.0.1:10000]
    X -->|freedom| S[目标网站]
```

所以：

- 机器上**一个入站端口都不用开**，`ss -lntp` 里只有 `127.0.0.1:10000`
- 不需要自己的域名，不需要申请证书（TLS 由 Cloudflare 边缘提供）
- 客户端连的是 Cloudflare 的 anycast IP，**你的机器 IP 不暴露**

---

## 快速开始

### 方式 A：面板 Web 控制台 / VNC（推荐）

没有 SSH 也能用。以 root 登录控制台，把 `argo-quick.sh` **整段复制粘贴**，回车。

### 方式 B：有 SSH 的话

```bash
curl -fsSL https://raw.githubusercontent.com/<你的用户名>/<仓库>/main/argo-quick.sh -o /tmp/a.sh
sh /tmp/a.sh
```

跑完会打印一条 `vless://` 链接，同时存到 `/root/argo-link.txt`。

---

## 脚本做了什么

| 步骤 | 动作 |
|---|---|
| 1 | 识别架构：`x86_64` / `aarch64` / `armv7l` |
| 2 | 缺 `unzip` 时自动装（`apt` / `apk` / `dnf` 都支持） |
| 3 | 下载 Xray `v24.9.30` + cloudflared 最新版；GitHub 直连失败自动走三个镜像 |
| 4 | 生成 UUID 和随机 WS 路径，写配置并校验，拉起两个进程 |
| 5 | 轮询最多 90 秒抓取隧道域名，拼出链接 |

落盘位置：

| 路径 | 内容 |
|---|---|
| `/opt/x/xray` | Xray 主程序 |
| `/usr/local/bin/cf` | cloudflared（改名为 `cf`，避免和别的服务撞名） |
| `/opt/x/c.json` | Xray 配置 |
| `/var/log/x.log` | Xray 日志（`loglevel: warning`，不记录访问内容） |
| `/var/log/cf.log` | cloudflared 日志 |
| `/root/argo-link.txt` | 节点链接 |

> Xray 固定在 `v24.9.30`，因为实测这个版本和 mihomo / Clash Meta 的兼容面最广。

---

## 输出长什么样

```
================ 节点链接 ================
vless://<uuid>@<随机域名>.trycloudflare.com:443?encryption=none&security=tls&sni=<随机域名>.trycloudflare.com&fp=chrome&alpn=http%2F1.1&type=ws&host=<随机域名>.trycloudflare.com&path=%2Fws1a2b3c4d#Argo-WS
==========================================
地址 <随机域名>.trycloudflare.com / 端口 443 / UUID <uuid> / 路径 /ws1a2b3c4d
已存 /root/argo-link.txt
```

---

## 客户端配置

### 直接导入

把 `vless://` 整条链接粘进客户端（v2rayN / v2rayNG / NekoBox / Shadowrocket / mihomo 都支持）。

### 手填参数

| 项 | 值 |
|---|---|
| 地址 | `<随机域名>.trycloudflare.com` |
| 端口 | `443` |
| UUID | 脚本输出的 UUID |
| 传输 | `ws` |
| TLS | 开 |
| SNI | **和地址完全相同** |
| Host 头 | **和地址完全相同** |
| 路径 | `/ws1a2b3c4d`（脚本输出的） |
| 指纹 | `chrome` |
| ALPN | `http/1.1` |

### mihomo / Clash Meta

```yaml
proxies:
  - name: Argo-WS
    type: vless
    server: <随机域名>.trycloudflare.com
    port: 443
    uuid: <uuid>
    network: ws
    tls: true
    servername: <随机域名>.trycloudflare.com
    client-fingerprint: chrome
    alpn: [http/1.1]
    ws-opts:
      path: /ws1a2b3c4d
      headers:
        Host: <随机域名>.trycloudflare.com
```

---

## 优选 IP

**这套方案可以直接用优选 IP。** 因为 Cloudflare 边缘是按 **SNI + Host 头**找隧道的，IP 只是把 TCP 送到某个边缘机房 —— 换 IP 不影响路由。

### 实测

拿一条真实隧道，用 8 个不同的 Cloudflare 边缘 IP 做 WS 升级：

| 边缘 IP | 结果 |
|---|---|
| 104.16.230.132 | `101 Switching Protocols` |
| 104.16.231.132 | `101` |
| 172.67.70.1 | `101` |
| 162.159.140.1 | `101` |
| 104.18.0.1 | `101` |
| 188.114.96.1 | `101` |
| 104.17.0.1 | `101` |
| 162.159.36.1 | 超时（该 IP 本身不通） |

**8 个里 7 个通**。换 IP 完全可行。

### 配置写法

只在客户端改 `server`，其它一律不动：

```yaml
proxies:
  - name: Argo-优选
    type: vless
    server: 104.18.0.1          # ← 换成你测出来的优选 IP
    port: 443
    uuid: <uuid>
    network: ws
    tls: true
    servername: <随机域名>.trycloudflare.com   # ← 必须还是域名，不能填 IP
    client-fingerprint: chrome
    alpn: [http/1.1]
    ws-opts:
      path: /ws1a2b3c4d
      headers:
        Host: <随机域名>.trycloudflare.com     # ← 必须还是域名
```

### 三条硬限制

1. **只能填 Cloudflare 的 IP。** 别的 CDN 的 IP 打不到这条隧道。
2. **端口只能是 `443` / `2053` / `2083` / `2087` / `2096` / `8443`。** Cloudflare 免费版回源只认这几个。
3. **`servername` 和 `Host` 必须是隧道域名。** 有些客户端会把 `server` 自动当 SNI 用，必须手动指定，否则 TLS 直接失败。

### 怎么测优选 IP

用 [CloudflareSpeedTest](https://github.com/XIU2/CloudflareSpeedTest)，**在你实际使用的网络环境里跑**，取延迟最低的 10 个 IP 填进客户端。

> 别人测出来的 IP 对你没有参考价值，路由不同。

### 效果边界

```
国内 → Cloudflare 边缘     ← 优选 IP 优化的是这一段，能省 50~150 ms
Cloudflare 边缘 → 你的机器  ← 走 CF 骨干网回源，这段改不了
```

所以优选 IP 能把"绕美国"变成"走香港/日本边缘"，但回源段还是从你机器所在机房出去。**机器在美西的话，总延迟仍然高**，优选 IP 只能削掉一半左右。

---

## 重启之后

临时隧道的域名**绑定在 cloudflared 进程上**。进程一退出（重启机器、被 OOM 杀、手动 kill），域名立即作废，重新拉就是新的随机域名。

| 触发条件 | 域名 | 说明 |
|---|---|---|
| 机器重启 | **变** | 进程没了 |
| cloudflared 被 OOM 杀 | **变** | 同上 |
| 网络短暂中断 | 不变 | 同进程内自动重连 |
| Cloudflare 侧回收 | **变** | 临时隧道无 SLA |

**重启后执行：**

```bash
sh /root/argo-restart.sh
```

这个脚本（`argo-restart.sh`）不重新下载、不重配，只做三件事：

1. 从 `/opt/x/c.json` **复用原来的 UUID 和路径**（所以客户端只需改地址）
2. 杀掉旧的 cloudflared，重新拉隧道
3. 15 秒左右打印新链接

首次使用需要先把 `argo-restart.sh` 存到机器上（用 `argo-restart-paste.txt` 那个自存版本，整段粘贴一次即可）。

> 注意：重跑 `argo-quick.sh` 会**重新生成 UUID 和路径**；只有 `argo-restart.sh` 才保留。

---

## 只有控制台，怎么连进机器（浏览器终端）

没有入站端口、SSH 也连不上时，用 `argo-console.sh`：**ttyd + Cloudflare Quick Tunnel**，把本机终端映射成一个 HTTPS 网页。

root 登录面板控制台，把 `argo-console.sh` **整段粘贴**执行。它会：

1. 下载 ttyd（约 1.3 MB）；cloudflared 已有就复用
2. 在 `127.0.0.1:17681` 起 ttyd，随机密码 + Basic Auth，可写
3. 用 quick tunnel 暴露成 `https://<随机>.trycloudflare.com`
4. 打印地址 / 用户名 / 密码，并存到 `/root/webterm.txt`

浏览器打开地址，输入 `admin` + 密码，就是 root 终端（可复制粘贴、中文正常、可滚动）。

| 项 | 说明 |
|---|---|
| 入站端口 | **不需要**，cloudflared 主动往外连 |
| 已有代理 | **不动**：只按 `/run/webterm-*.pid` 清理自己上次起的进程 |
| 域名变化 | cloudflared 进程退出后重跑脚本即可，密码会重新生成 |
| 安全 | URL 随机 + Basic Auth，不要把地址密码发给别人 |
| 关闭 | `kill $(cat /run/webterm-ttyd.pid) $(cat /run/webterm-cf.pid)` |
| 429 报错 | `quick tunnel provisioning failed with status 429` = CF 限流，等 1~2 分钟重跑 |

**要真 SSH 客户端（scp / VS Code）**：Quick Tunnel 只转 HTTP/WebSocket，不转裸 TCP，不能直接 `ssh -p`。两条路：

- **有域名**：Cloudflare Named Tunnel + Access（`cloudflared tunnel login` → `create` → ingress `ssh://localhost:22` → `route dns`），本地 `cloudflared access ssh --hostname ssh.example.com` 配 `ProxyCommand`。
- **没域名**：chisel 等 WS 隧道套在 quick tunnel 后面，或直接用上面的浏览器终端。

---

## 防封能力评估

| 维度 | 评级 | 依据 |
|---|---|---|
| **抗封 IP** | ★★★★★ | 客户端连的是 Cloudflare anycast IP，你的机器没有任何公网入口，封不到 |
| **抗封 SNI** | ★☆☆☆☆ | 证书是 `*.trycloudflare.com`，TLS 1.3 的 SNI 明文可见，按后缀批量处理成本极低 |
| **抗主动探测** | ★★★☆☆ | 探测者看到 `Server: cloudflare` + 404，和普通 Cloudflare 站点无异 |
| **流量特征** | ★★★☆☆ | WS over TLS，TLS 由 CF 终结，指纹是 CF 的（全国网站共用，不算特征） |
| **稳定性** | ★★☆☆☆ | 临时隧道无 SLA、并发受限、域名随机 |

**一句话：抗封 IP 是天花板，抗封域名是地板。**

要提升只能换成 **named tunnel + 自己的域名**：SNI 变成 `node.yourdomain.com`，跟普通网站完全一样，而且域名固定、重启自恢复、客户端配置永不变。

---

## 安全与信任模型

```mermaid
flowchart LR
    A[你的设备] -->|TLS 1.3| B[Cloudflare 边缘]
    B -->|内部隧道| C[你的机器]
    C -->|原始连接| D[目标网站]
```

| Cloudflare 能看到 | Cloudflare 看不到 |
|---|---|
| 你的真实 IP | 你访问哪个网站（在 VLESS 载荷里） |
| 隧道域名 | 网页内容（HTTPS 端到端） |
| 流量大小、时间、时长 | 密码、表单、Cookie |
| 你在使用代理这件事 | DNS 查询（客户端走远程 DNS 时） |

**内容为什么安全：** 外层 TLS 由 Cloudflare 建立，它只能解开这一层；里面装的是你到目标网站的原始 TLS 流，那层它没有密钥。

### 三个真实的泄露点

1. **明文 HTTP 网站。** 访问 `http://` 的站，内容在 VLESS 载荷里就是明文，Cloudflare 和你的机器都能看到。
2. **DNS 泄露。** 客户端没开远程 DNS（`fake-ip` + `remote-dns`）时，域名查询走本地 ISP，运营商能看到你访问了哪些站。
3. **链接泄露 = 节点被盗用。** `vless://` 里的 UUID 就是唯一凭证，谁拿到谁能用你的机器做出口。

### 和 Reality 的对比

| | Argo + WS | Reality |
|---|---|---|
| 中间人 | Cloudflare + 机房 | 只有机房 |
| 谁能解密内容 | 都不能（HTTPS 下） | 都不能 |
| 谁知道你真实 IP | Cloudflare、机房 | 机房 |
| 抗封 IP | 强 | 弱（IP 直接暴露） |
| 抗封域名 | 弱 | 强 |

两者互补：**Argo 抗封 IP，Reality 抗封域名**。

敏感操作（网银、公司内网）建议直连或走 Reality，不要走 CDN 链路。

---

## 常见问题

**Q：为什么不用端口转发？**
端口转发配额往往只有 1 个（给 SSH 用了），或者机器压根没有公网 IP。Argo 不需要任何入站端口。

**Q：下载卡住 / 超时？**
脚本内置三个 GitHub 镜像（`ghfast.top`、`gh-proxy.com`、`ghproxy.net`），直连失败会自动切换。都失败就是机器整体出网有问题。

**Q：cloudflared 退出 1，日志 `quick tunnel provisioning failed with status 429`？**
Cloudflare 对无账号临时隧道按 IP 限流，不是脚本或配置问题。新版脚本已内置重试（最多 6 次，每次间隔 20s）；手动重拉可等 1~2 分钟再执行 `sh /root/argo-restart.sh`。短时间内反复重跑更容易触发。长期用请上 named tunnel（需域名 + CF 账号），不受此限流。

**Q：链接导入后连不上？**
按顺序查三处：① `servername` 和 `Host` 是否都等于隧道域名；② 路径是否带上前导 `/`；③ `alpn` 是否设成 `http/1.1`。Cloudflare 的 WS 走 h2 会握手失败。

**Q：能长期用吗？**
临时隧道无 SLA，Cloudflare 可能随时回收。长期用请上 named tunnel。

**Q：支持 UDP 吗？**
不支持。cloudflared 只转发 TCP / HTTP / WS，Hysteria2、TUIC 这类 QUIC 协议过不去。

**Q：内存占用多少？**
Xray 空载约 10 MB（RssAnon），cloudflared 约 20 MB。64 MB 的容器能跑，但并发上来会紧张。

---

## 卸载

```bash
[ -n "$(pidof xray)" ] && kill $(pidof xray)
[ -n "$(pidof cf)" ] && kill $(pidof cf)
rm -rf /opt/x /usr/local/bin/cf /var/log/x.log /var/log/cf.log /root/argo-link.txt
```

---

## 文件说明

| 文件 | 用途 |
|---|---|
| `argo-quick.sh` | 首次部署，整段粘贴或 `sh` 执行 |
| `argo-restart.sh` | 重启后重新拉隧道，复用 UUID 和路径 |
| `argo-restart-paste.txt` | `argo-restart.sh` 的自存版，粘一次就永久落盘 |
| `argo-console.sh` | 只有控制台时开浏览器终端（ttyd + quick tunnel） |

---

## 免责声明

本项目仅用于网络技术研究与个人学习。请遵守你所在地区的法律法规，以及所使用服务商的服务条款。作者不对任何滥用行为负责。

## License

MIT
