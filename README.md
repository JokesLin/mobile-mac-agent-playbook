# Mobile Mac Agent Playbook

> 把一台常开的 Apple Silicon Mac 变成随身 AI 工作站：用手机和 iPad 随时远控本地多 Agent 干活，同时解决合盖断网、Clash/Tailscale 路由冲突与非局域网弱网三大高频痛点。

## 为什么做这个方案

- **零额外云服务器成本**：直接复用手头常开的 Mac 本地环境、本地文件和多个 CLI / GUI Agent。
- **双轨远控更省心**：日常发任务、看进度不需要一直盯着高耗流量的桌面画面；遇到系统弹窗、重登或网络异常时，又需要随时能接管完整图形界面。
- **聚焦真实踩坑**：本仓库整理自本人 MacBook Air（M1, 16 GB）上的长期运行配置与排障记录，重点记录"为什么会出问题、怎么验证真的修好了、以及哪些边界目前只能取舍"。

> **关于本仓库的定位与边界**：  
> 这不是一个大而全的开源软件，而是一份**问题导向的系统串联实战手册**。辅助脚本与配置整理借助 AI 协作编写，本人负责需求拆解、方案选型、真机实测与稳定性 / 安全边界验证。个人自用沉淀，按需更新。

---

## 整体架构

```mermaid
flowchart LR
    Phone["手机 / iPad mini"] -->|"80% 日常任务与对话"| T3["T3 Code 移动端"]
    Phone -->|"20% GUI 弹窗与排障"| UU["UU 远程"]
    T3 -->|"加密隧道 (cloudflared)"| Tunnel["Cloudflare Tunnel 出口"]
    UU -->|"国内低延迟中继"| Daemon["UURemote Daemon / Agent"]
    Tunnel --> Mac["MacBook Air (M1, 16 GB)"]
    Daemon --> Mac
    subgraph MacEnv["macOS 运行基座"]
        KeepAwake["LaunchAgent: caffeinate -s + pmset"]
        Clash["Clash Verge TUN (路由/DNS 排除)"]
        Agents["本地多 Agent 服务 (仅监听 127.0.0.1)"]
    end
    Mac --- MacEnv
```

---

## 实测环境

| 角色 | 设备 / 工具 | 说明 |
| --- | --- | --- |
| 算力与执行宿主 | MacBook Air（M1，16 GB，macOS） | 无风扇低功耗，插电常开跑本地 Agent |
| 移动端主控 | Android 手机 / iPad mini | 手机碎片时间下指令，iPad 看长输出与多窗口 |
| 主远控链路 | T3 Code 移动端 + 内置 `cloudflared` | 轻量文本与事件流，外网下无需自建公网 IP |
| 兜底远控链路 | UU 远程（系统级 Daemon + Agent） | 负责 macOS 权限弹窗、应用重启、网络排障 |
| 代理与分流 | Clash Verge Rev（`verge-mihomo` TUN 模式） | 通过排除网段、DNS 过滤与域名嗅探跳过避免冲突 |
| 保活方案 | macOS `launchd` + `/usr/bin/caffeinate -s` | 插电状态实测连续持有 `PreventSystemSleep` 超过 200 小时 |

---

## 不同远控路线怎么选？

| 路线 | 外网延迟与稳定性 | 手机小屏友好度 | 流量消耗 | 适合什么场景 |
| --- | --- | --- | --- | --- |
| **T3 Code 移动端（Tunnel）** | 高（轻量文本/事件） | 极高 | 极低 | 80% 日常派发任务、查进度、批准操作 |
| **UU 远程（国内中继 GUI）** | 中高（弱网可降画质） | 中 | 中高 | 20% 兜底：系统授权弹窗、重启软件、修代理 |
| **SSH + tmux** | 极高 | 中偏低（敲键繁琐） | 极低 | 习惯纯命令行、自己维护公网/组网链路 |
| **Moonlight / 桌面串流** | 依赖 P2P / 带宽 | 中 | 高 | 局域网或优质宽带下操作高帧率 GUI |

> 一句话结论：**日常用轻量级 Agent 控制端 + 异常用国内中继 GUI 兜底**，在非局域网弱网环境下远比"全天候远程桌面"省电、省流量、也更稳定。

---

## 验证指标（怎么判断这套方案真的跑通了）

1. **长期保活生效**：插电运行 `pmset -g assertions`，能看到 `caffeinate` 持续持有 `PreventSystemSleep`，而不是只靠某个应用内置的临时防休眠开关。
2. **Clash TUN 与隧道/组网共存**：`netstat -rn -f inet` 中目标排除网段不落入 Clash 的 `utun`；`scutil --dns` 与实际隧道连通正常。
3. **无裸露公网端口**：本地 Agent Web / Bridge 服务仅绑定 `127.0.0.1`，Clash 关闭 `allow-lan`，路由器不做端口转发。

---

## 文档与文件导航

### 核心文档
1. [01 - 双轨远控分工：T3 手机端 + UU 远程](./docs/01-remote-stack.md)
2. [02 - 坑 1：Mac 合盖断网与 24/7 保活](./docs/02-mac-clamshell.md)
3. [03 - 坑 2：Clash Verge TUN 与 Tailscale / 隧道冲突排查](./docs/03-clash-tailscale.md)
4. [04 - 坑 3：非局域网（校园网 / 流量 / 双层 NAT）体验差怎么办](./docs/04-wan-experience.md)
5. [05 - 安全基线与公开分享脱敏清单](./docs/05-security-checklist.md)

### 可直接复用的脚本与配置
- [scripts/keepawake.sh](./scripts/keepawake.sh)：管理 `com.local.caffeinate-nosleep` LaunchAgent 的交互式 / CLI 脚本（支持 `on` / `off` / `status` / `timer`）
- [configs/clash-verge-snippet.yaml](./configs/clash-verge-snippet.yaml)：脱敏后的 Clash Verge Rev（mihomo）覆写片段（`tun.route-exclude-address`、`sniffer.skip-domain`、`dns.fake-ip-filter`、`rules`）

---

## 待补素材（公开前可选）

转为 Public 前，可在 `assets/` 目录补充 2～3 张**已完成隐私打码**的截图：
- `assets/mobile-t3-demo.png`：手机端 T3 Code 派发演示任务的界面（新建干净演示目录，隐藏个人路径与会话列表）
- `assets/pmset-assertions.png`：`keepawake.sh status` 实测输出截图
- `assets/clash-routing-check.png`：排除路由前后的 `netstat -rn -f inet` 对比（打码真实局域网与校园网 IP）

## License

[MIT](./LICENSE) © 2026 JokesLin
