#!/bin/sh
# ER1 wired-only first-boot network defaults.
# No wireless UCI settings are created or modified.
# WAN/PPPoE credentials remain user-managed.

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
[ $? -eq 0 ] || { echo 'ER1 network defaults configuration failed' >&2; exit 1; }
# Do not modify network.wan PPPoE username/password.
exit 0
