# 02 - 坑 1：Mac 合盖断网与 24/7 保活

> 症状：Mac 放着不动或合上盖子一段时间后，手机端突然提示离线；再掀开盖子，发现 Agent 任务中断、隧道重连失败，甚至要等十几秒 Wi-Fi 才恢复。

## 为什么 Mac 会自己睡掉？

macOS 的电源策略默认面向"省电笔记本"，而不是"常开工作站"。主要有三个叠加因素：

1. **系统睡眠与网络断开**：一旦进入睡眠，TCP 长连接（`cloudflared` 隧道、远程桌面心跳）会超时断开。
2. **电池与插电策略不同**：`caffeinate -s` 仅在**插电（AC Power）**时阻止系统睡眠；拔电时 macOS 会强制忽略 `-s` 断言。
3. **只靠单个 App 的防休眠开关不可靠**：应用崩溃、重启或切换空闲状态时断言会丢失；而且在合盖无外接显示器的情况下，单靠普通空闲防休眠（`-i`）也未必能一直保住连接。

---

## 已验证的基座配置：`pmset` + `caffeinate -s`

### 1. 电源参数拆分（插电稳跑，电池保命）

用 `pmset -g custom` 核对，核心思路是**插电保持永不休眠与 TCP 保活，电池保留默认省电保护**：

| 参数 | `AC Power`（插电） | `Battery Power`（电池） | 说明 |
| --- | --- | --- | --- |
| `sleep` | `0` | `1` | 插电禁止系统空闲睡眠；拔电尽快睡 |
| `disksleep` | `0` | `10` | 插电防止磁盘停转拖慢任务 |
| `displaysleep` | `10` | `5` | 屏幕 10 分钟后自动熄灭（省电、防烧屏，不影响后台） |
| `tcpkeepalive` | `1` | `0` | 插电保持后台 TCP 心跳不断 |
| `lowpowermode` | `0` | `1` | 插电全速，离电自动进低电量模式 |

### 2. 独立用户级 LaunchAgent：`com.local.caffeinate-nosleep`

相比在终端里手动挂一个 `caffeinate`（关终端窗口就停），更好的做法是写成用户级 `LaunchAgent`：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.local.caffeinate-nosleep</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/caffeinate</string>
        <string>-s</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
```

> 实测状态：在 MacBook Air（M1，插电）上，该 LaunchAgent 已连续稳定持有 `PreventSystemSleep` 断言超过 200 小时；T3 Code 自身的 `keepAwakeWhileAgentsWork` 已设为 `false`，避免多层开关互相覆盖。

### 3. 一键管理脚本：`scripts/keepawake.sh`

本仓库附带了实测在用的管理脚本 [scripts/keepawake.sh](../scripts/keepawake.sh)：

```bash
chmod +x scripts/keepawake.sh

./scripts/keepawake.sh status   # 查看电源、LaunchAgent 与真实 PreventSystemSleep 断言
./scripts/keepawake.sh on       # 创建并启用常驻防睡眠（插电生效）
./scripts/keepawake.sh off      # 卸载并禁用（出门塞包前记得关，或拔电）
./scripts/keepawake.sh timer    # 临时防空闲睡眠（1-1440 分钟，电池也生效）
```

> 直接双击运行（改为 `.command` 后缀）会进入交互式菜单。

---

## 合盖场景的 3 种做法与散热取舍（针对无风扇 M1）

MacBook Air（M1）是**无风扇设计**，且依赖键盘面辅助散热，合盖长期高负载需要权衡稳定性和温度：

| 方案 | 优点 | 风险 / 代价 | 推荐度 |
| --- | --- | --- | --- |
| **A. 半掩/微开盖 + `displaysleep 10`**（日常推荐） | 散热最好、屏幕自动熄灭不刺眼、无需改系统 `disablesleep` | 桌面上占一点空间 | ★★★★★ |
| **B. 虚拟显示器（BetterDisplay）或 HDMI/USB-C 假负载 + 合盖插电** | 既能完整合盖，又保留远控桌面正常分辨率与刷新 | 满载跑任务时键盘与屏幕贴合处积热偏高 | ★★★☆☆ |
| **C. 临时 `sudo pmset -a disablesleep 1`** | 拔电/合盖也能强制不睡 | **高风险**：忘关后塞进背包可能严重过热并耗干电量；升级系统后还容易忘恢复 | ★☆☆☆☆（仅临时应急） |

> 安全提醒：如果确实用过 `sudo pmset -a disablesleep 1`，任务结束后务必执行 `sudo pmset -a disablesleep 0` 恢复。

---

## 验证命令（不要靠感觉，看真实断言）

```bash
# 1. 核对插电与电池电源参数
pmset -g custom

# 2. 确认 caffeinate 真的持有了 PreventSystemSleep（插电状态）
pmset -g assertions
```

正常情况下，在 `Listed by owning process:` 下能看到类似输出：

```text
pid <PID>(caffeinate): [...] PreventSystemSleep named: "caffeinate command-line tool"
    Details: caffeinate asserting forever
```

如果显示服务在运行，但 `pmset -g assertions` 里没有 `PreventSystemSleep`，优先检查 Mac 是否处于**电池供电**状态。
