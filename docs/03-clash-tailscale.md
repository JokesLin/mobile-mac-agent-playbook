# 03 - 坑 2：Clash Verge TUN 与 Tailscale / 隧道冲突排查

> 症状：Clash Verge 开启 TUN 模式后，明明已经在分流规则 `rules:` 里写了 `IP-CIDR,100.64.0.0/10,DIRECT,no-resolve`，Tailscale 仍然连不上、MagicDNS 失效、或者 `cloudflared` 隧道频繁断连、重连慢。

这是 macOS 上同时跑 Clash（`verge-mihomo`）TUN 模式与异地组网 / 隧道工具时最经典、也最容易被误诊的坑。

---

## 三层根因拆解

### 根因 1：内核路由表优先级 > 应用层 `rules:` 规则（最隐蔽）

当你开启 Clash Verge 的：

```yaml
tun:
  enable: true
  auto-route: true
  strict-route: true
  device: utun1024
```

mihomo 会在 macOS 内核路由表里写入一批覆盖几乎全网的汇总路由，例如：

```text
1         198.18.0.1   UGSc  utun1024
2/7       198.18.0.1   UGSc  utun1024
...
64/2      198.18.0.1   UGSc  utun1024   <-- 覆盖了 64.0.0.0 ~ 127.255.255.255！
128.0/2   198.18.0.1   UGSc  utun1024
```

注意：**Tailscale 的 CGNAT 网段 `100.64.0.0/10` 正好落在 `64/2` 里面**。  
数据包甚至还没机会交给 Tailscale 的 `utun` 网卡，就已经被内核先扔进 Clash 的 `utun1024` 里了。即便你在 `rules:` 里写了 `DIRECT`，它依然经历了一次"进错虚拟网卡再转出去"的劫持过程，UDP 打洞、DERP 回落与点对点连接都会异常。

### 根因 2：DNS 劫持与 `fake-ip` 破坏 MagicDNS 和 STUN

开启 `dns-hijack`（接管 53 端口）和 `fake-ip` 后：
- Tailscale 的 `*.ts.net` 域名或 `100.100.100.100` MagicDNS 查询可能被拦截或返回 `198.18.x.x` 假 IP；
- `+.stun.*.*` 探测被 fake-ip 干扰，导致穿透状态误判、被迫走中继。

### 根因 3：协议嗅探（Sniffer）误改隧道流量目标

在 `sniffer.enable: true` 且启用 `override-destination: true` 时，如果未跳过隧道域名，`cloudflared`（`+.argotunnel.com`、`+.cftunnel.com`、`+.trycloudflare.com`）与 Apple 推送（`+.push.apple.com`）容易被 sniff 改写目标，引发偶发断连或延迟飙升。

---

## 修复方案

可以直接参考仓库里的完整脱敏片段：[configs/clash-verge-snippet.yaml](../configs/clash-verge-snippet.yaml)。核心改动只有三处：

### 1. 在 `tun.route-exclude-address` 中显式排除组网网段与特殊内网

```yaml
tun:
  enable: true
  auto-detect-interface: true
  auto-route: true
  strict-route: true
  stack: mixed
  dns-hijack:
    - any:53
    - tcp://any:53
  route-exclude-address:
    - 100.64.0.0/10          # Tailscale / CGNAT 网段，避免被 64/2 吞入 Clash TUN
    - fd7a:115c:a1e0::/48    # Tailscale IPv6 网段
    # - 10.0.0.0/8           # 按需替换为你的校园网或内网网段
```

> 说明：`strict-route: true` 会收紧流量逃逸路径，增强代理一致性，但代价是**所有必须绕过 TUN 的网段都必须显式写进 `route-exclude-address`**。如果排查校园网内网认证或组网始终异常，可临时把 `strict-route` 改为 `false` 做对比测试。

### 2. 在 `sniffer.skip-domain` 中跳过隧道与推送域名

```yaml
sniffer:
  skip-domain:
    - +.push.apple.com
    - +.argotunnel.com
    - +.cftunnel.com
```

### 3. 在 `dns.fake-ip-filter` 中放行 Tailscale、STUN 与 Cloudflare Tunnel

```yaml
dns:
  fake-ip-filter:
    - '*.lan'
    - '*.local'
    - '+.stun.*.*'
    - '+.stun.*.*.*'
    - '+.ts.net'
    - '+.tailscale.com'
    - '+.tailscale.io'
    - '+.argotunnel.com'
    - '+.cftunnel.com'
    - '+.trycloudflare.com'
```

同时在 `rules:` 顶部保留对应 `DIRECT`（作为双重兜底，并给 `IP-CIDR` 加上 `no-resolve` 避免触发多余 DNS 查询）：

```yaml
rules:
  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve
  - DOMAIN-SUFFIX,ts.net,DIRECT
  - DOMAIN-SUFFIX,tailscale.com,DIRECT
  - DOMAIN-SUFFIX,tailscale.io,DIRECT
```

> 小技巧：在 Clash Verge Rev 里，建议把上述片段放进**全局 Merge（覆写）或脚本**中，而不是直接手改生成的 `clash-verge.yaml`，否则下次更新订阅会被覆盖。

---

## 验证命令（改完立刻自查）

```bash
# 1. 查看内核 IPv4 路由表，确认 100.64.0.0/10 没有被粗暴归入 Clash 的 utun
netstat -rn -f inet

# 2. 查看 macOS 实际生效的 DNS 与 split-DNS 解析器
scutil --dns

# 3. 检查虚拟网卡列表（留意 Clash TUN 与组网接口是否同时存在）
ifconfig -l

# 4. 如果启用了 Tailscale，进一步确认连接模式是 direct 还是 relay
tailscale status
tailscale netcheck
```

### DNS 模式补充建议
如果开启了 `enhanced-mode: fake-ip` 仍遇到部分本地软件或内网认证不兼容，可以对比测试 `enhanced-mode: redir-host`（配合 `respect-rules: true` 与分域 `nameserver-policy`），避免第三方客户端缓存到 `198.18.0.x` 假地址。
