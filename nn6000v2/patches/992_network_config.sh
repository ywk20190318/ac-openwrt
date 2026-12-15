#!/bin/sh
# ============================================================
# 网络初始化配置脚本
# 首次启动时自动配置 WiFi 和 PPPoE 宽带
# WiFi 采用一次性初始化：保留用户后续在 LuCI/UCI 中的修改
# ============================================================

# ==================== WiFi 配置 ====================
# 5G WiFi 设置
WIFI_5G_SSID="500/5"
WIFI_5G_KEY="88888888"
WIFI_5G_CHANNEL=157
WIFI_5G_TXPOWER=24

# 2.4G WiFi 设置
WIFI_2G_SSID="500/5"
WIFI_2G_KEY="88888888"
WIFI_2G_CHANNEL=auto
WIFI_2G_TXPOWER=22

# ==================== PPPoE 宽带配置 ====================
# 填写你的宽带账号密码，使用 "-" 表示跳过配置
# 在 GitHub Actions 构建时可以通过输入参数自动替换此处的值
PPPOE_USERNAME="-"
PPPOE_PASSWORD="-"
# ============================================================

board_name=$(cat /tmp/sysinfo/board_name 2>/dev/null)
wifi_changed=0
network_changed=0

configure_wifi() {
    local radio="$1"
    local band="$2"
    local channel="$3"
    local htmode="$4"
    local txpower="$5"
    local ssid="$6"
    local key="$7"
    local encryption="${8:-psk2+ccmp}"
    local current_encryption

    # 不在缺少对应无线设备/默认接口时创建不完整的 UCI 配置。
    if ! uci -q get "wireless.radio${radio}" >/dev/null 2>&1 ||
       ! uci -q get "wireless.default_radio${radio}" >/dev/null 2>&1; then
        echo "WiFi: radio${radio} 或 default_radio${radio} 不存在，跳过"
        return 0
    fi

    # 已有有效加密配置表示用户或系统已完成配置，不覆盖 SSID/密码/信道/开关。
    current_encryption=$(uci -q get "wireless.default_radio${radio}.encryption" 2>/dev/null)
    if [ -n "$current_encryption" ] && [ "$current_encryption" != "none" ]; then
        echo "WiFi: radio${radio} 已配置（encryption=$current_encryption），保留现有设置"
        return 0
    fi

    if ! uci -q batch <<EOF
set wireless.radio${radio}.band="${band}"
set wireless.radio${radio}.channel="${channel}"
set wireless.radio${radio}.htmode="${htmode}"
set wireless.radio${radio}.mu_beamformer='1'
set wireless.radio${radio}.country='US'
set wireless.radio${radio}.txpower="${txpower}"
set wireless.radio${radio}.cell_density='0'
set wireless.radio${radio}.disabled='0'
set wireless.default_radio${radio}.ssid="${ssid}"
set wireless.default_radio${radio}.encryption="${encryption}"
set wireless.default_radio${radio}.key="${key}"
set wireless.default_radio${radio}.ieee80211k='1'
set wireless.default_radio${radio}.time_advertisement='2'
set wireless.default_radio${radio}.time_zone='CST-8'
set wireless.default_radio${radio}.bss_transition='1'
set wireless.default_radio${radio}.wnm_sleep_mode='1'
set wireless.default_radio${radio}.wnm_sleep_mode_no_keys='1'
EOF
    then
        echo "WiFi: radio${radio} UCI 配置失败" >&2
        return 1
    fi

    wifi_changed=1
    echo "WiFi: radio${radio} 初始化完成（${band}, channel=${channel}）"
}

link_nn6000v2_wifi_cfg() {
    configure_wifi 0 '5g' "$WIFI_5G_CHANNEL" 'HE80' "$WIFI_5G_TXPOWER" "$WIFI_5G_SSID" "$WIFI_5G_KEY" &&
        configure_wifi 1 '2g' "$WIFI_2G_CHANNEL" 'HT20' "$WIFI_2G_TXPOWER" "$WIFI_2G_SSID" "$WIFI_2G_KEY"
}

setup_pppoe() {
    if [ "$PPPOE_USERNAME" = "-" ] || [ "$PPPOE_PASSWORD" = "-" ]; then
        echo "PPPoE: 使用占位符，跳过配置"
        return 0
    fi

    if [ ! -f /etc/config/network ]; then
        echo "PPPoE: network 配置文件不存在"
        return 1
    fi

    local wan_proto
    local wan_username
    local wan_password
    wan_proto=$(uci -q get network.wan.proto)
    wan_username=$(uci -q get network.wan.username)
    wan_password=$(uci -q get network.wan.password)

    if [ "$wan_proto" = "pppoe" ] && [ -n "$wan_username" ] && [ "$wan_username" != "-" ] &&
       [ -n "$wan_password" ] && [ "$wan_password" != "-" ]; then
        echo "PPPoE: 已配置有效账号，跳过"
        return 0
    fi

    if ! uci -q batch <<EOF
set network.wan.proto='pppoe'
set network.wan.username='${PPPOE_USERNAME}'
set network.wan.password='${PPPOE_PASSWORD}'
set network.wan.keepalive='5 3'
set network.wan.demand='0'
EOF
    then
        echo "PPPoE: UCI 配置失败" >&2
        return 1
    fi

    uci commit network || return 1
    network_changed=1
    echo "PPPoE: 配置完成 - 用户名: ${PPPOE_USERNAME}"
}

case "$board_name" in
    link,nn6000-v2)
        if link_nn6000v2_wifi_cfg; then
            if [ "$wifi_changed" -eq 1 ]; then
                uci commit wireless || exit 1
                need_restart=1
            else
                need_restart=0
            fi
        else
            echo "WiFi: 初始化失败，保留当前网络服务状态" >&2
            exit 1
        fi
        ;;
    *)
        need_restart=0
        ;;
esac

setup_pppoe || exit 1

if [ "$need_restart" -eq 1 ] || [ "$network_changed" -eq 1 ]; then
    /etc/init.d/network restart
fi
