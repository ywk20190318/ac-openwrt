#!/bin/sh
# ============================================================
# NN6000V2 网络初始化
# 参考 meverify-hyh/Link_NN6000V2 的基础网络配置
# 仅初始化无线；不写入、不重置 network.wan / PPPoE 账号
# WiFi 采用一次性初始化，保留用户后续在 LuCI/UCI 中的修改
# ============================================================

# ==================== WiFi 默认配置 ====================
# 5GHz
WIFI_5G_SSID="500/5"
WIFI_5G_KEY="88888888"
WIFI_5G_CHANNEL=157
WIFI_5G_TXPOWER=18

# 2.4GHz
WIFI_2G_SSID="500/5"
WIFI_2G_KEY="88888888"
WIFI_2G_CHANNEL=auto
WIFI_2G_TXPOWER=18

board_name=$(cat /tmp/sysinfo/board_name 2>/dev/null)
wifi_changed=0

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

    # 已有有效加密配置表示无线已初始化，不覆盖用户设置。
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
    echo "WiFi: radio${radio} 初始化完成（${band}, channel=${channel}, txpower=${txpower} dBm）"
}

link_nn6000v2_wifi_cfg() {
    configure_wifi 0 '5g' "$WIFI_5G_CHANNEL" 'HE80' "$WIFI_5G_TXPOWER" "$WIFI_5G_SSID" "$WIFI_5G_KEY" &&
        configure_wifi 1 '2g' "$WIFI_2G_CHANNEL" 'HT20' "$WIFI_2G_TXPOWER" "$WIFI_2G_SSID" "$WIFI_2G_KEY"
}

case "$board_name" in
    link,nn6000-v2)
        if link_nn6000v2_wifi_cfg; then
            if [ "$wifi_changed" -eq 1 ]; then
                uci commit wireless || exit 1
                /etc/init.d/network restart
            fi
        else
            echo "WiFi: 初始化失败，保留当前网络服务状态" >&2
            exit 1
        fi
        ;;
esac

# Remove stale UCI definitions that would expose forbidden virtual devices in LuCI.
remove_forbidden_virtual_devices() {
    local section name device ifname item

    for section in $(uci -q show network | sed -n 's/^network\\.\\([^.=]*\\)=device$/\\1/p'); do
        name=$(uci -q get "network.${section}.name" 2>/dev/null)
        case "$name" in
            dummy0|erspan0)
                uci -q delete "network.${section}" || return 1
                echo "Removed forbidden network device definition: $name"
                ;;
        esac
    done

    for section in $(uci -q show network | sed -n 's/^network\\.\\([^.=]*\\)=interface$/\\1/p'); do
        device=$(uci -q get "network.${section}.device" 2>/dev/null)
        ifname=$(uci -q get "network.${section}.ifname" 2>/dev/null)
        case "$device" in
            dummy0|erspan0)
                uci -q delete "network.${section}" || return 1
                echo "Removed interface bound to forbidden device: $device"
                continue
                ;;
        esac
        for item in $ifname; do
            case "$item" in
                dummy0|erspan0)
                    uci -q delete "network.${section}" || return 1
                    echo "Removed interface bound to forbidden device: $item"
                    break
                    ;;
            esac
        done
    done
}

remove_forbidden_virtual_devices || {
    echo "Failed to remove dummy0/erspan0 network configuration" >&2
    exit 1
}

# LAN/WAN DNS、IPv6 EUI-64 与 DHCP 默认值（uci-defaults 首次启动执行）
# Remove optional list values separately: UCI batch may abort on deleting a
# value that does not exist in a fresh default configuration.
uci -q delete network.wan.dns >/dev/null 2>&1 || true
uci -q delete dhcp.lan.dhcp_option >/dev/null 2>&1 || true
uci -q batch <<'EOF'
set network.wan.peerdns='0'
add_list network.wan.dns='223.5.5.5'
add_list network.wan.dns='8.8.8.8'
add_list network.wan.dns='119.29.29.29'
add_list dhcp.lan.dhcp_option='6,223.5.5.5,8.8.8.8,119.29.29.29'
set dhcp.lan.leasetime='1d'
set network.lan.ip6ifaceid='eui64'
commit network
commit dhcp
EOF
[ $? -eq 0 ] || { echo 'Network defaults configuration failed' >&2; exit 1; }
# 不修改 network.wan 的 PPPoE username/password。
exit 0
