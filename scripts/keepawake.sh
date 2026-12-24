#!/bin/bash
# ============================================
#  macOS 防睡眠服务管理脚本 (MIT License)
#  说明：借助 AI 协作整理，经 Apple Silicon Mac 真机实测。
#
#  LaunchAgent: com.local.caffeinate-nosleep
#  程序: /usr/bin/caffeinate -s
#
#  用法:
#    ./keepawake.sh          → 进入交互菜单（若重命名为 .command 可双击运行）
#    ./keepawake.sh on       → 开启 / 修复常驻防睡眠（仅插电生效）
#    ./keepawake.sh off      → 关闭并禁用登录自启
#    ./keepawake.sh status   → 查看电源、配置文件与真实防睡眠断言状态
#    ./keepawake.sh timer    → 临时防空闲睡眠（1–1440 分钟，电池也生效）
# ============================================

LABEL="com.local.caffeinate-nosleep"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
DOMAIN="gui/$(id -u)"

# ---------- 颜色 ----------
if [ -t 1 ]; then
    B=$'\033[1m'; DIM=$'\033[2m'; RST=$'\033[0m'
    GRN=$'\033[32m'; YEL=$'\033[33m'; RED=$'\033[31m'; CYN=$'\033[36m'
else
    B=''; DIM=''; RST=''; GRN=''; YEL=''; RED=''; CYN=''
fi

# ---------- 基础查询 ----------
plist_exists() { [ -f "$PLIST" ]; }

job_loaded() { launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; }

job_pid() {
    launchctl print "$DOMAIN/$LABEL" 2>/dev/null \
        | awk -F' = ' '/^[[:space:]]*pid = / { print $2; exit }' | tr -d ' '
}

job_disabled() {
    launchctl print-disabled "$DOMAIN" 2>/dev/null \
        | grep -q "\"$LABEL\"[[:space:]]*=>[[:space:]]*\(true\|disabled\)"
}

# caffeinate 是否真的持有「阻止系统睡眠」断言
assertion_held() {
    local p="$1"
    [ -n "$p" ] && pmset -g assertions 2>/dev/null \
        | grep -q "pid ${p}(caffeinate).*PreventSystemSleep"
}

power_info() {
    local line
    line=$(pmset -g batt 2>/dev/null | head -1)
    case "$line" in
        *"AC Power"*) POWER="插电 (AC 电源)" ;;
        *"Battery Power"*) POWER="电池供电" ;;
        "" ) POWER="未知 (pmset 无输出)" ;;
        *) POWER="$line" ;;
    esac
}

# ---------- 创建配置文件 ----------
plist_create() {
    mkdir -p "$HOME/Library/LaunchAgents" || return 1
    cat > "$PLIST" <<'PLIST_EOF'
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
PLIST_EOF
    chmod 600 "$PLIST"
    plist_exists
}

# ---------- 打印状态 ----------
show_status() {
    power_info
    local pid loaded disabled
    loaded=0; job_loaded && loaded=1
    pid=$(job_pid)
    disabled=0; job_disabled && disabled=1

    echo "${CYN}────────────────────────────────────────────${RST}"
    echo " ${B}电源${RST}     : ${POWER}"
    if [ "$POWER" = "插电 (AC 电源)" ]; then
        echo "             ${DIM}插电状态下 caffeinate -s 生效，可阻止系统睡眠${RST}"
    else
        echo "             ${YEL}电池供电时 caffeinate -s 不生效 (macOS 限制)，需插上电源${RST}"
    fi

    if plist_exists; then
        echo " ${B}配置文件${RST} : ${GRN}✓ 存在${RST}  ${DIM}$PLIST${RST}"
    else
        echo " ${B}配置文件${RST} : ${YEL}✗ 缺失${RST}  ${DIM}$PLIST${RST}"
    fi

    if [ "$loaded" -eq 1 ] && [ -n "$pid" ]; then
        if assertion_held "$pid"; then
            echo " ${B}服务状态${RST} : ${GRN}● 运行中${RST}  PID ${pid}  ${GRN}(已持有防睡眠断言)${RST}"
        else
            echo " ${B}服务状态${RST} : ${YEL}● 运行中${RST}  PID ${pid}  ${YEL}(断言未生效，可能未插电)${RST}"
        fi
    elif [ "$loaded" -eq 1 ]; then
        echo " ${B}服务状态${RST} : ${YEL}● 已加载，但进程未运行${RST}"
    elif [ "$disabled" -eq 1 ]; then
        echo " ${B}服务状态${RST} : ${RED}○ 已关闭${RST}  ${DIM}(已禁用，登录时不会自启)${RST}"
    else
        echo " ${B}服务状态${RST} : ${RED}○ 未加载${RST}  ${DIM}(当前未运行，登录时也不会自启)${RST}"
    fi
    echo "${CYN}────────────────────────────────────────────${RST}"
}

# ---------- 开启 ----------
do_on() {
    echo ""
    if ! plist_exists; then
        echo ">>> 配置文件不存在，正在创建……"
        if ! plist_create; then
            echo "${RED}>>> 创建失败: $PLIST${RST}"
            return 1
        fi
        echo ">>> 已创建: $PLIST"
    fi

    echo ">>> 正在开启防睡眠服务……"
    launchctl enable "$DOMAIN/$LABEL" || return 1
    job_loaded || launchctl bootstrap "$DOMAIN" "$PLIST" || return 1
    sleep 1

    local pid
    pid=$(job_pid)
    if [ -z "$pid" ] && job_loaded; then
        # 已加载但没进程：强制重启一次
        launchctl kickstart -k "$DOMAIN/$LABEL" 2>/dev/null
        sleep 1
        pid=$(job_pid)
    fi

    if [ -n "$pid" ]; then
        echo "${GRN}>>> 已开启，防睡眠服务运行中 (PID $pid)${RST}"
        power_info
        if [ "$POWER" != "插电 (AC 电源)" ]; then
            echo "${YEL}>>> 提醒: 当前是电池供电，caffeinate -s 不会生效，插上电源才有效${RST}"
        fi
        return 0
    else
        power_info
        echo "${RED}>>> 开启失败，请检查配置: $PLIST${RST}"
        return 1
    fi
}

# ---------- 关闭 ----------
do_off() {
    echo ""
    echo ">>> 正在关闭防睡眠服务……"
    launchctl disable "$DOMAIN/$LABEL" || return 1
    if job_loaded; then launchctl bootout "$DOMAIN/$LABEL" || return 1; fi
    sleep 1

    if job_loaded || [ -n "$(job_pid)" ]; then
        echo "${RED}>>> 关闭失败，服务仍在运行 (PID $(job_pid))${RST}"
        return 1
    fi

    echo "${GRN}>>> 已关闭：服务已卸载并禁用，其他程序或系统电源设置仍可能阻止睡眠${RST}"
    echo "${DIM}    (配置文件保留在 ${PLIST}，随时可选 2 重新开启)${RST}"
    return 0
}

# ---------- 临时防空闲睡眠 ----------
do_timer() {
    printf "临时阻止空闲睡眠的分钟数 1–1440，电池也生效，回车取消："
    read -r n || return 0
    [ -z "$n" ] && return 0
    case "$n" in
        *[!0-9]*) echo "${RED}>>> 分钟数超出范围${RST}"; return 1 ;;
    esac
    if [ "${#n}" -gt 4 ]; then
        echo "${RED}>>> 分钟数超出范围${RST}"
        return 1
    fi
    m=$((10#$n))
    if [ "$m" -lt 1 ] || [ "$m" -gt 1440 ]; then
        echo "${RED}>>> 分钟数超出范围${RST}"
        return 1
    fi
    echo "计时中，按 Ctrl+C 可提前结束；不改变常驻开关。"
    /usr/bin/caffeinate -i -t "$((m * 60))"
}

# ---------- 菜单 ----------
do_menu() {
    while true; do
        echo ""
        echo "${CYN}━━ 防睡眠 ━━${RST}"
        echo "  1  查看状态"
        echo "  2  开启常驻防睡眠并随登录启动（仅插电）"
        echo "  3  关闭常驻并禁用登录启动"
        echo "  4  临时防空闲睡眠"
        echo "  0  退出"
        printf "请选择："
        read -r key || return 0
        case "$key" in
            0|q) return 0 ;;
            1) show_status ;;
            2) do_on ;;
            3) do_off ;;
            4) do_timer ;;
            *) echo "请输入菜单中的数字。" ;;
        esac
    done
}

case "${1:-menu}" in
    on|ON|enable|start) do_on ;;
    off|OFF|disable|stop) do_off ;;
    status|s|st) show_status ;;
    timer|t) do_timer ;;
    menu) do_menu ;;
    *) echo '用法：./keepawake.sh [on|off|status|timer|menu]' >&2; exit 2 ;;
esac
