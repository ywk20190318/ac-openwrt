#!/usr/bin/env bash
# Validate the resolved package set after removing upstream NSS LAG defaults.
# Docker variant permits ttyd because luci-app-dockerman depends on it.

set -e

# Determine nn6000v2 path
if [ -d "nn6000v2" ]; then
    NN6000V2_PATH="nn6000v2"
elif [ -d "../nn6000v2" ]; then
    NN6000V2_PATH="../nn6000v2"
else
    echo "Error: nn6000v2 directory not found!"
    exit 1
fi

BASE_PATH=$(cd "$NN6000V2_PATH" && pwd)

Dev=${1:?Usage: build.sh <device-config> [debug|release] [standard|docker]}
Build_Mod=${2:-release}
Build_Variant=${3:-standard}
BUILD_DATE=${BUILD_DATE:-$(date +'%Y%m%d')}

case "$Build_Variant" in
    standard|docker) ;;
    *) echo "Error: build variant must be standard or docker." >&2; exit 1 ;;
esac

case "$Dev" in
    *nowifi*)
        echo "Error: NoWiFi firmware targets are disabled; build the WiFi-enabled device only." >&2
        exit 1
        ;;
esac

CONFIG_FILE="$BASE_PATH/configs/$Dev.config"

if [[ ! -f $CONFIG_FILE ]]; then
    echo "Config not found: $CONFIG_FILE"
    exit 1
fi

# Use environment variables or defaults for repo config
REPO_URL=${REPO_URL:-https://github.com/VIKINGYFY/immortalwrt.git}
REPO_BRANCH=${REPO_BRANCH:-main}
BUILD_DIR=${BUILD_DIR:-imm-nss}
COMMIT_HASH=${COMMIT_HASH:-none}

configure_nginx_webserver() {
    local luci_makefile_path="$BASE_PATH/../$BUILD_DIR/feeds/luci/collections/luci/Makefile"

    if [ ! -f "$luci_makefile_path" ]; then
        echo "Error: LuCI collection Makefile not found: $luci_makefile_path" >&2
        return 1
    fi

    if grep -q '+luci-light' "$luci_makefile_path"; then
        sed -i 's/+luci-light/+luci-nginx/g' "$luci_makefile_path"
    elif ! grep -q '+luci-nginx' "$luci_makefile_path"; then
        echo "Error: cannot identify the LuCI webserver collection dependency." >&2
        return 1
    fi

    echo "LuCI collection configured to use Nginx instead of uhttpd."
}

verify_nginx_webserver_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    for package in luci-nginx nginx-ssl nginx-mod-luci nginx-mod-ubus uwsgi uwsgi-luci-support; do
        if ! grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Error: required Nginx/LuCI package is missing after defconfig: $package" >&2
            return 1
        fi
    done

    if grep -Eq '^CONFIG_PACKAGE_(uhttpd|uhttpd-mod-[^=]+)=y$' "$config_path"; then
        echo "Error: uhttpd or one of its modules is still selected." >&2
        grep -E '^CONFIG_PACKAGE_(uhttpd|uhttpd-mod-[^=]+)=y$' "$config_path" >&2
        return 1
    fi

    if grep -q '^CONFIG_PACKAGE_luci-light=y$' "$config_path"; then
        echo "Error: luci-light is still selected and may reintroduce uhttpd." >&2
        return 1
    fi

    echo "Nginx/LuCI package dependency checks passed; uhttpd packages are disabled."
}


remove_virtual_network_device_defaults() {
    local target_mk="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/Makefile"
    local tmp_file="${target_mk}.tmp"

    [ -f "$target_mk" ] || {
        echo "Missing Qualcomm target package defaults: $target_mk" >&2
        return 1
    }

    # The upstream target defaults pull in NSS GRE/EoGRE managers and the
    # NSS LAG manager. GRE/EoGRE registers erspan0; the LAG manager pulls in
    # kmod-bonding. Remove these optional defaults while retaining generic
    # kmod-gre and the normal NSS datapath/bridge stack.
    awk '$1 != "kmod-qca-nss-drv-eogremgr" && $1 != "kmod-qca-nss-drv-gre" && $1 != "kmod-qca-nss-drv-lag-mgr" { print }' \
        "$target_mk" > "$tmp_file"
    mv "$tmp_file" "$target_mk"

    if grep -Eq '^[[:space:]]*kmod-qca-nss-drv-(eogremgr|gre|lag-mgr)([[:space:]\\]|$)' "$target_mk"; then
        echo "NSS GRE/EoGRE/LAG defaults were not removed from qualcommax target." >&2
        return 1
    fi

    echo "Removed upstream NSS GRE/EoGRE/LAG manager defaults; generic kmod-gre remains available."
}

install_virtual_device_cleanup_service() {
    local overlay="$BASE_PATH/../$BUILD_DIR/files"
    local init_script="$overlay/etc/init.d/cleanup-virtual-devices"
    local rc_link="$overlay/etc/rc.d/S99cleanup-virtual-devices"

    mkdir -p "$overlay/etc/init.d" "$overlay/etc/rc.d"
    cat > "$init_script" <<'EOF'
#!/bin/sh /etc/rc.common
# Remove unwanted runtime netdevices after NSS and netifd have initialized.
# NSS virtual-interface support remains enabled; only these two device names
# are removed from the running network namespace.
START=99
STOP=10

start() {
    local dev
    for dev in dummy0 erspan0; do
        if ip link show dev "$dev" >/dev/null 2>&1; then
            ip link set dev "$dev" down >/dev/null 2>&1 || true
            if ip link delete dev "$dev" >/dev/null 2>&1; then
                logger -t cleanup-virtual-devices "removed $dev"
            else
                logger -t cleanup-virtual-devices -p daemon.warning "could not remove $dev; driver may own a non-deletable interface"
            fi
        fi
    done

    # Also remove stale UCI device/interface definitions so LuCI does not
    # retain entries after the runtime netdevices have disappeared.
    local section name device ifname item
    for section in $(uci -q show network | sed -n 's/^network\\.\\([^.=]*\\)=device$/\\1/p'); do
        name=$(uci -q get "network.$section.name" 2>/dev/null)
        case "$name" in
            dummy0|erspan0) uci -q delete "network.$section" || true ;;
        esac
    done
    for section in $(uci -q show network | sed -n 's/^network\\.\\([^.=]*\\)=interface$/\\1/p'); do
        device=$(uci -q get "network.$section.device" 2>/dev/null)
        ifname=$(uci -q get "network.$section.ifname" 2>/dev/null)
        case "$device" in
            dummy0|erspan0) uci -q delete "network.$section" || continue ;;
        esac
        for item in $ifname; do
            case "$item" in
                dummy0|erspan0) uci -q delete "network.$section" || true; break ;;
            esac
        done
    done
    uci -q commit network
}
EOF
    chmod 0755 "$init_script"
    ln -snf ../init.d/cleanup-virtual-devices "$rc_link"

    [ -x "$init_script" ] && [ -L "$rc_link" ] || {
        echo "Failed to install final-image virtual-device cleanup service." >&2
        return 1
    }
    echo "Installed late-boot cleanup for dummy0/erspan0; NSS virtual interfaces stay enabled."
}

fix_nss_disabled_feature_detection() {
    local drv_mk="$BASE_PATH/../$BUILD_DIR/package/qca-nss/qca-nss-drv/Makefile"
    local ecm_mk="$BASE_PATH/../$BUILD_DIR/package/qca-nss/qca-nss-ecm/Makefile"

    [[ -s "$drv_mk" && -s "$ecm_mk" ]] || {
        echo "Qualcomm NSS driver/ECM Makefiles are missing." >&2
        return 1
    }

    python3 - "$drv_mk" "$ecm_mk" <<'PY'
from pathlib import Path
import sys

drv = Path(sys.argv[1])
ecm = Path(sys.argv[2])

old_drv = "ifeq ($(strip $(CONFIG_NSS_DRV_$(1)_ENABLE) $(foreach package,$(2),$(CONFIG_PACKAGE_$(package)))),)"
new_drv = "ifeq ($(strip $(filter y m,$(CONFIG_NSS_DRV_$(1)_ENABLE) $(foreach package,$(2),$(CONFIG_PACKAGE_$(package))))),)"
old_ecm = "ifneq ($(CONFIG_PACKAGE_kmod-gre)$(CONFIG_PACKAGE_kmod-gre6),)"
new_ecm = "ifneq ($(filter y m,$(CONFIG_PACKAGE_kmod-gre) $(CONFIG_PACKAGE_kmod-gre6)),)"

drv_text = drv.read_text()
ecm_text = ecm.read_text()
if old_drv in drv_text:
    drv_text = drv_text.replace(old_drv, new_drv)
elif new_drv not in drv_text:
    raise SystemExit("Unrecognized NSS driver feature-detection logic; refusing unsafe patch.")
if old_ecm in ecm_text:
    ecm_text = ecm_text.replace(old_ecm, new_ecm)
elif new_ecm not in ecm_text:
    raise SystemExit("Unrecognized NSS ECM GRE feature-detection logic; refusing unsafe patch.")
drv.write_text(drv_text)
ecm.write_text(ecm_text)
PY

    grep -Fq '$(filter y m,$(CONFIG_NSS_DRV_$(1)_ENABLE)' "$drv_mk" || {
        echo "NSS driver feature-detection fix was not applied." >&2
        return 1
    }
    grep -Fq '$(filter y m,$(CONFIG_PACKAGE_kmod-gre) $(CONFIG_PACKAGE_kmod-gre6))' "$ecm_mk" || {
        echo "NSS ECM GRE feature-detection fix was not applied." >&2
        return 1
    }

    echo "NSS feature detection now treats only y/m package selections as enabled; disabled GRE cannot be re-enabled by explicit n values."
}

verify_virtual_interface_packages() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local network_script="$BASE_PATH/patches/992_network_config.sh"
    local package

    # Package/kernel exclusions prevent device creation; also require first-boot
    # cleanup of stale UCI device/interface entries so LuCI cannot list them.
    grep -q '^remove_forbidden_virtual_devices()' "$network_script" || {
        echo "First-boot dummy0/erspan0 UCI cleanup is missing." >&2
        return 1
    }
    grep -q 'dummy0|erspan0' "$network_script" || {
        echo "Forbidden virtual device names are not covered by UCI cleanup." >&2
        return 1
    }

    for package in \
        kmod-dummy kmod-gre6 \
        kmod-qca-nss-drv-gre kmod-qca-nss-drv-eogremgr kmod-qca-nss-drv-lag-mgr \
        kmod-bonding; do
        if grep -Eq "^CONFIG_PACKAGE_${package}=(y|m)$" "$config_path"; then
            echo "Forbidden virtual-interface package is selected: ${package}" >&2
            return 1
        fi
    done

    if grep -Eiq '^[[:space:]]*DEFAULT_PACKAGES[^#]*(docker|dockerd|dockerman)' \
        "$BASE_PATH/../$BUILD_DIR/target/linux"/*/Makefile \
        "$BASE_PATH/../$BUILD_DIR/target/linux"/*/*/Makefile 2>/dev/null; then
        echo "Docker/Dockerman remains in a target DEFAULT_PACKAGES list." >&2
        return 1
    fi

    echo "Dummy, GRE6, NSS GRE/EoGRE/LAG managers and bonding are excluded; generic kmod-gre remains available."
}

verify_docker_kernel_config() {
    [[ "$Build_Variant" == "docker" ]] || return 0
    local kernel_config
    kernel_config=$(find "$BASE_PATH/../$BUILD_DIR/build_dir" -type f -path '*/linux-*/.config' -print -quit)
    [ -n "$kernel_config" ] || {
        echo "Kernel .config not found for Docker feature validation." >&2
        return 1
    }
    local option
    for option in CGROUPS CGROUP_DEVICE CGROUP_FREEZER CGROUP_PIDS MEMCG \
        NAMESPACES NET_NS PID_NS UTS_NS IPC_NS USER_NS SECCOMP SECCOMP_FILTER \
        NET_CLS_CGROUP CGROUP_NET_PRIO \
        FHANDLE OVERLAY_FS; do
        grep -q "^CONFIG_${option}=y$" "$kernel_config" || {
            echo "Docker kernel feature is not enabled: CONFIG_${option}" >&2
            return 1
        }
    done
    for option in BRIDGE_NETFILTER VETH IP_VS IP_NF_NAT IP6_NF_IPTABLES IP6_NF_NAT NETFILTER_XT_MATCH_PHYSDEV; do
        grep -Eq "^CONFIG_${option}=(y|m)$" "$kernel_config" || {
            echo "Docker bridge/NAT kernel module is not enabled: CONFIG_${option}" >&2
            return 1
        }
    done
    echo "Docker cgroup, namespace, seccomp, OverlayFS, bridge, veth and NAT kernel features verified."
}

verify_core_kernel_filesystems() {
    local kernel_config
    kernel_config=$(find "$BASE_PATH/../$BUILD_DIR/build_dir" -type f -path '*/linux-*/.config' -print -quit)

    [ -n "$kernel_config" ] || {
        echo "Kernel .config not found after target/linux/prepare." >&2
        return 1
    }

    # VLAN 802.1Q is built into this upstream kernel; it is not a standalone kmod package.
    grep -q '^CONFIG_VLAN_8021Q=y$' "$kernel_config" || {
        echo "802.1Q VLAN support is not built into the kernel." >&2
        return 1
    }
    # OverlayFS and SquashFS are built into this upstream kernel, not separate kmod packages.
    grep -q '^CONFIG_OVERLAY_FS=y$' "$kernel_config" || {
        echo "OverlayFS is not built into the kernel." >&2
        return 1
    }
    grep -q '^CONFIG_SQUASHFS=y$' "$kernel_config" || {
        echo "SquashFS is not built into the kernel." >&2
        return 1
    }

    echo "Kernel filesystem checks passed: built-in OverlayFS and SquashFS; F2FS package is selected."
}

verify_virtual_interface_kernel_config() {
    local kernel_config
    kernel_config=$(find "$BASE_PATH/../$BUILD_DIR/build_dir" -type f -path '*/linux-*/.config' -print -quit)

    if [ -z "$kernel_config" ]; then
        echo "Kernel .config not found after target/linux/prepare." >&2
        return 1
    fi

    # Keep NSS virtual-interface support enabled. Generic kernel support is
    # not itself a build failure; only dummy0/erspan0 runtime devices are cleaned
    # by the late-boot service installed into the final image.
    echo "Kernel virtual-interface support retained; runtime device cleanup is deferred to late boot."
}


enforce_builtin_nss_ecm_selection() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"

    echo "Ensuring Qualcomm NSS ECM is embedded in the standard firmware image (after defconfig)."

    # defconfig currently demotes this nonshared Qualcomm kernel package from
    # the requested image selection (y) to a standalone module (m), despite
    # all mandatory dependencies remaining built in. Restore the explicit
    # firmware selection after Kconfig normalization, before any prepare/build
    # target can consume the resolved configuration.
    for dependency in \
        CONFIG_TARGET_qualcommax \
        CONFIG_PACKAGE_ethtool \
        CONFIG_PACKAGE_kmod-nf-conntrack \
        CONFIG_PACKAGE_kmod-qca-nss-drv \
        CONFIG_NSS_DRV_CRYPTO_ENABLE \
        CONFIG_NSS_DRV_IPV6_ENABLE \
        CONFIG_NSS_DRV_PPPOE_ENABLE \
        CONFIG_NSS_DRV_VIRT_IF_ENABLE; do
        grep -qx "${dependency}=y" "$config_path" || {
            echo "Cannot embed NSS ECM: required dependency is not built in: ${dependency}" >&2
            return 1
        }
    done

    python3 - "$config_path" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
lines = path.read_text().splitlines()
key = "CONFIG_PACKAGE_kmod-qca-nss-ecm"
matches = [i for i, line in enumerate(lines) if line.startswith(key + "=") or line == "# " + key + " is not set"]
if len(matches) != 1:
    raise SystemExit(f"Expected exactly one {key} setting, found {len(matches)}")
old = lines[matches[0]]
if old != key + "=y":
    lines[matches[0]] = key + "=y"
    path.write_text("\n".join(lines) + "\n")
    print(f"Restored built-in firmware selection: {old} -> {key}=y")
else:
    print(f"Built-in firmware selection retained: {key}=y")
PY

    grep -qx 'CONFIG_PACKAGE_kmod-qca-nss-ecm=y' "$config_path" || {
        echo "NSS ECM was not retained as a built-in firmware package." >&2
        return 1
    }
}

verify_core_firmware_packages() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    for package in \
        kmod-ath kmod-ath11k kmod-ath11k-ahb \
        ath11k-firmware-ipq6018-ddwrt ath11k-firmware-qcn9074-ddwrt \
        kmod-dsa ethtool nss-firmware nss-eip-firmware \
        kmod-qca-nss-drv kmod-qca-nss-ecm kmod-qca-nss-dp kmod-qca-ssdk \
        kmod-qca-nss-crypto \
        luci-nginx nginx-ssl nginx-mod-luci nginx-mod-ubus uwsgi uwsgi-luci-support \
        dnsmasq-full ppp ppp-mod-pppoe luci-proto-ppp luci-proto-ipv6 \
        kmod-ppp kmod-pppox kmod-pppoe \
        kmod-nft-core kmod-nft-nat kmod-nf-nat kmod-nf-nat6 \
        kmod-nf-conntrack kmod-nf-conntrack-netlink \
        kmod-tcp-bbr \
        kmod-fs-exfat kmod-fs-vfat kmod-fs-ext4 kmod-fs-f2fs kmod-fs-ntfs3 kmod-fs-squashfs \
        kmod-usb-acm kmod-usb-ehci kmod-usb-ohci \
        kmod-usb-serial-qualcomm kmod-usb-serial-option kmod-usb-serial-wwan \
        kmod-usb-storage kmod-usb-storage-extras kmod-usb-storage-uas \
        kmod-usb2 kmod-usb3 kmod-usb-dwc3 kmod-usb-xhci-hcd \
        kmod-nft-fullcone kmod-nft-offload kmod-nft-bridge kmod-nft-queue kmod-nft-netdev \
        kmod-tun kmod-wireguard kmod-sched-core kmod-sched-cake kmod-ifb kmod-sched-ctinfo; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required firmware package is missing after defconfig: ${package}" >&2
            echo "Resolved config state for ${package}:" >&2
            local package_key="CONFIG_PACKAGE_${package}"
            if grep -q "^${package_key}=" "$config_path"; then
                grep -E "^${package_key}=" "$config_path" >&2
            elif grep -q "^# ${package_key} is not set$" "$config_path"; then
                grep -E "^# ${package_key} is not set$" "$config_path" >&2
            else
                echo "${package_key} is absent from .config" >&2
            fi
            echo "Qualcomm NSS feature/dependency state after defconfig:" >&2
            for key in CONFIG_TARGET_qualcommax CONFIG_TARGET_qualcommax_ipq60xx CONFIG_BONDING CONFIG_NSS_DRV_CRYPTO_ENABLE CONFIG_NSS_DRV_IPV6_ENABLE CONFIG_NSS_DRV_PPPOE_ENABLE CONFIG_NSS_DRV_VIRT_IF_ENABLE CONFIG_PACKAGE_kmod-bonding CONFIG_PACKAGE_kmod-qca-nss-drv CONFIG_PACKAGE_kmod-qca-nss-ecm CONFIG_PACKAGE_kmod-qca-nss-dp CONFIG_PACKAGE_kmod-qca-nss-crypto CONFIG_PACKAGE_kmod-qca-ssdk CONFIG_PACKAGE_kmod-nf-conntrack CONFIG_PACKAGE_kmod-pppoe CONFIG_PACKAGE_ethtool; do
                grep -E "^${key}=" "$config_path" >&2 || true
                grep -E "^# ${key} is not set$" "$config_path" >&2 || true
            done
            if [[ -s tmp/.packageinfo ]]; then
                grep -F -A 30 -m 1 "Package: ${package}" tmp/.packageinfo >&2 || true
            fi
            return 1
        }
    done

    echo "NN6000V2 core firmware package set verified."
}

verify_no_docker_and_modular_packages() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local pkg

    if [[ "$Build_Variant" == "standard" ]]; then
        if grep -Eiq '^CONFIG_PACKAGE_(docker|dockerd|containerd|runc|luci-app-dockerman)=(y|m)$' "$config_path"; then
            echo "Docker runtime and management packages must be absent from standard firmware." >&2
            return 1
        fi
        grep -q '^CONFIG_PACKAGE_kmod-veth=m$' "$config_path" || {
            echo "kmod-veth must remain an optional APK in standard firmware." >&2
            return 1
        }
    else
        for pkg in docker dockerd containerd runc docker-compose ttyd ucode-mod-socket \
            luci-app-dockerman ca-certificates btrfs-progs libseccomp tini firewall4 \
            iptables-nft ip6tables-nft xtables-nft kmod-nft-compat kmod-ipt-core \
            libnftnl libiptext libiptext6 libiptext-nft libxtables iptables-mod-extra \
            kmod-ip6tables kmod-ipt-nat6 kmod-nf-conntrack kmod-nf-nat kmod-br-netfilter kmod-veth kmod-ipt-conntrack kmod-ipt-extra \
            kmod-ipt-nat kmod-ipt-physdev kmod-nf-ipvs; do
            grep -q "^CONFIG_PACKAGE_${pkg}=y$" "$config_path" || {
                echo "Docker dependency or Dockerman UI missing after defconfig: ${pkg}" >&2
                return 1
            }
        done
        if grep -Eq '^CONFIG_PACKAGE_kmod-dummy=(y|m)$' "$config_path"; then
            echo "Docker macvlan selected forbidden kmod-dummy; dummy0 must remain absent." >&2
            return 1
        fi
        if ! grep -Eq '^# CONFIG_DOCKER_NET_MACVLAN is not set$|^CONFIG_DOCKER_NET_MACVLAN=n$' "$config_path"; then
            echo "Docker macvlan must be disabled to prevent kmod-dummy/dummy0." >&2
            return 1
        fi
        if grep -Eq '^CONFIG_PACKAGE_(iptables-zz-legacy|xtables-legacy|ip6tables-zz-legacy)=(y|m)$' "$config_path"; then
            echo "Docker must use iptables-nft with firewall4; legacy iptables is forbidden." >&2
            return 1
        fi
    fi

    for pkg in \
        kmod-fs-cifs kmod-fs-nfs \
        kmod-netlink-diag kmod-tls \
        kmod-usb-printer kmod-usb-net \
        kmod-usb-net-cdc-ncm kmod-usb-net-huawei-cdc-ncm kmod-usb-net-cdc-ether \
        kmod-usb-net-qmi-wwan kmod-usb-net-cdc-mbim kmod-usb-net-rndis \
        kmod-usb-net-rtl8150 kmod-usb-net-rtl8152 kmod-usb-net-asix \
        kmod-usb-net-asix-ax88179 kmod-usb-net-cdc-eem kmod-usb-net-cdc-subset \
        kmod-usb-net-ipheth kmod-usb-net-sierrawireless \
        rng-tools htop fuse-utils ntfs3-mount openssh-sftp-server \
        tcpdump wget-ssl mtr-nojson socat iperf3 sgdisk openssl-util \
        resize2fs qrencode smartmontools-drivedb usbutils xz-utils \
        uqmi libqmi umbim libmbim usb-modeswitch; do
        grep -q "^CONFIG_PACKAGE_${pkg}=m$" "$config_path" || {
            echo "Optional package must be built as standalone APK: ${pkg}" >&2
            return 1
        }
    done
    echo "Docker variant checks passed ($Build_Variant)."
}
verify_no_bonding_package() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local key

    if grep -Eq '^CONFIG_PACKAGE_kmod-bonding=(y|m)$' "$config_path"; then
        echo "Forbidden kmod-bonding package is selected; NSS LAG is not used on this device." >&2
        echo "Resolved bonding/LAG configuration:" >&2
        for key in \
            CONFIG_NSS_DRV_LAG_ENABLE \
            CONFIG_PACKAGE_kmod-qca-nss-drv-lag-mgr \
            CONFIG_PACKAGE_kmod-bonding \
            CONFIG_BONDING; do
            grep -E "^${key}=" "$config_path" >&2 || true
            grep -E "^# ${key} is not set$" "$config_path" >&2 || true
        done
        if [[ -s "$BASE_PATH/../$BUILD_DIR/tmp/.packageinfo" ]]; then
            grep -F -A 30 -m 1 "Package: kmod-bonding" \
                "$BASE_PATH/../$BUILD_DIR/tmp/.packageinfo" >&2 || true
        fi
        return 1
    fi

    echo "Forbidden kmod-bonding package is not selected."
}

verify_no_optional_plugins() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local pkg
    local -a excluded_plugins=(
        luci-app-store luci-app-istorex taskd luci-lib-taskd luci-lib-xterm luci-lib-ipkg
        luci-app-quickstart luci-app-lucky luci-app-oaf luci-app-adguardhome
        luci-app-passwall luci-app-passwall2 luci-app-homeproxy luci-app-v2raya
        luci-app-zerotier luci-app-easytier luci-app-tailscale luci-app-smartdns
        luci-app-autoreboot luci-theme-argon luci-app-argon-config luci-app-ttyd
    )
    # Dockerman requires the ttyd backend; only the Docker variant may select it.
    if [[ "$Build_Variant" != "docker" ]]; then
        excluded_plugins+=(ttyd)
    fi
    for pkg in "${excluded_plugins[@]}"; do
        grep -Eq "^CONFIG_PACKAGE_${pkg}=(y|m)$" "$config_path" && { echo "Excluded plugin selected: ${pkg}" >&2; return 1; }
    done
    for spec in \
        luci-app-openclash=y luci-app-diskman=y luci-app-quickfile=y vlmcsd=y luci-app-vlmcsd=y \
        pbr=m luci-app-pbr=m miniupnpd-nftables=m luci-app-upnp=m sqm-scripts=m luci-app-sqm=m \
        wireguard-tools=m luci-proto-wireguard=m igmpproxy=m omcproxy=m udpxy=m; do
        pkg="${spec%%=*}"
        expected="${spec#*=}"
        grep -qx "CONFIG_PACKAGE_${pkg}=${expected}" "$config_path" || { echo "Requested package missing/wrong: ${pkg}=${expected}" >&2; return 1; }
    done
    echo "Requested plugin selection and explicit exclusions verified."
}
verify_wifi_packages_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package
    for package in kmod-ath kmod-ath11k kmod-ath11k-ahb ath11k-firmware-ipq6018-ddwrt ath11k-firmware-qcn9074-ddwrt; do
        if ! grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Error: required Wi-Fi driver/firmware package is missing after defconfig: $package" >&2
            return 1
        fi
    done
    echo "Wi-Fi driver and firmware package checks passed."
}

verify_kernel_partition_size() {
    local image_mk="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/image/ipq60xx.mk"
    [ -f "$image_mk" ] || { echo "Missing target image definition: $image_mk" >&2; return 1; }
    sed -n '/link_nn6000-common/,/endef/p' "$image_mk" | grep -q 'KERNEL_SIZE := 12288k' || {
        echo "Error: Link NN6000 kernel partition must be 12288k (12 MiB)." >&2
        return 1
    }
    echo "Link NN6000 kernel partition verified: 12288k (12 MiB)."
}

verify_ipv6_packages_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    grep -q '^CONFIG_IPV6=y$' "$config_path" || {
        echo "IPv6 kernel protocol stack is not enabled." >&2
        return 1
    }

    for package in kmod-nf-nat6 kmod-nf-log6 kmod-nf-reject6; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required IPv6 base package is missing: ${package}" >&2
            return 1
        }
    done

    for package in kmod-nf-ipt6 kmod-ip6tables kmod-ip6tables-extra kmod-ip6-tunnel kmod-sit kmod-fou kmod-fou6 kmod-ipsec6 kmod-ip6-vti kmod-xfrm-interface; do
        if grep -q "^CONFIG_PACKAGE_${package}=m$" "$config_path"; then
            echo "Optional IPv6 APK module selected: ${package}"
        elif grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Optional IPv6 support resolved as built-in by Kconfig: ${package}"
        else
            echo "Optional IPv6 module not selected by defconfig; skipping without disabling IPv6 core: ${package}"
        fi
    done

    echo "IPv6 base packages verified; available optional modules remain ABI-matched APKs."
}

verify_flow_offloading_defaults() {
    local settings_script="$BASE_PATH/patches/991_custom_settings"
    grep -q 'flow_offloading=1' "$settings_script" || {
        echo "nftables software flow offloading default is missing." >&2
        return 1
    }
    if grep -q 'flow_offloading_hw=' "$settings_script"; then
        echo "Do not force the hardware-offload flag before validating the Qualcomm NSS/ECM path." >&2
        return 1
    fi
    echo "Software flow offloading is enabled; the upstream hardware-offload setting is preserved."
}

verify_native_fullcone() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    for package in \
        kmod-nft-fullcone kmod-nft-nat \
        kmod-nft-offload kmod-nft-bridge kmod-nft-queue kmod-nft-netdev; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required native nftables FullCone package is missing: ${package}" >&2
            return 1
        }
    done

    if grep -Eq '^CONFIG_PACKAGE_(fullconenat-sonic|luci-app-fullconenat-sonic)=(y|m)$' "$config_path"; then
        echo "SONiC FullCone packages must not be selected with the native backend." >&2
        return 1
    fi

    echo "Native nftables FullCone package set verified."
}
apply_config() {
    \cp -f "$CONFIG_FILE" "$BASE_PATH/../$BUILD_DIR/.config"

    if [[ "$Build_Variant" == "docker" ]]; then
        local docker_overlay="$BASE_PATH/configs/docker.config"
        [ -s "$docker_overlay" ] || {
            echo "Missing Docker overlay: $docker_overlay" >&2
            return 1
        }
        cat "$docker_overlay" >> "$BASE_PATH/../$BUILD_DIR/.config"
        echo "Applied Docker firmware overlay."
    fi
}

fix_netfilter_kmod_clash() {
    local include_netfilter_mk="$BASE_PATH/../$BUILD_DIR/include/netfilter.mk"
    local netfilter_mk="$BASE_PATH/../$BUILD_DIR/package/kernel/linux/modules/netfilter.mk"

    if [ ! -f "$include_netfilter_mk" ]; then
        echo "Netfilter include file not found: $include_netfilter_mk" >&2
        return 1
    fi

    if [ ! -f "$netfilter_mk" ]; then
        echo "Netfilter makefile not found: $netfilter_mk" >&2
        return 1
    fi

    if grep -q 'CONFIG_IP_NF_IPTABLES_LEGACY, $(P_V4)ip_tables, ge 6.12' "$include_netfilter_mk" && \
       grep -q 'CONFIG_IP6_NF_IPTABLES_LEGACY, $(P_V6)ip6_tables, ge 6.12' "$include_netfilter_mk" && \
       grep -q 'DEPENDS:=+(!(LINUX_6_12||LINUX_6_18)):kmod-iptables' "$netfilter_mk"; then
        echo "Netfilter kmod clash workaround already applied"
        return 0
    fi

    if grep -q '$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables),))' "$include_netfilter_mk"; then
        echo "Updating NF_IPT mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables),))@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables, lt 6.12),))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables, lt 6\.12)/a$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES_LEGACY, $(P_V4)ip_tables, ge 6.12),))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET)))' "$include_netfilter_mk"; then
        echo "Updating IPT_CORE userland mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET)))@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, lt 6.12)))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, lt 6\.12))/a$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES_LEGACY, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, ge 6.12)))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables),))' "$include_netfilter_mk"; then
        echo "Updating NF_IPT6 mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables),))@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables, lt 6.12),))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables, lt 6\.12)/a$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES_LEGACY, $(P_V6)ip6_tables, ge 6.12),))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6)))' "$include_netfilter_mk"; then
        echo "Updating IPT_IPV6 userland mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6)))@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6, lt 6.12)))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP6_NF_IPTABLES, ip6t_icmp6, lt 6\.12))/a$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES_LEGACY, ip6t_icmp6, ge 6.12)))' "$include_netfilter_mk"
    fi

    if grep -q 'DEPENDS:=+!LINUX_6_12:kmod-iptables' "$netfilter_mk"; then
        echo "Applying netfilter kmod clash workaround for Linux 6.12/6.18..."
        sed -i 's/DEPENDS:=+!LINUX_6_12:kmod-iptables/DEPENDS:=+(!(LINUX_6_12||LINUX_6_18)):kmod-iptables/' "$netfilter_mk"
        return 0
    fi

    echo "Netfilter kmod clash workaround applied successfully"
}

install_qca_nss_ecm_compat_patch() {
    local source_patch="$BASE_PATH/packages/qca-nss-ecm/patches/016-compat-conntrack-notifier-linux-6.18.patch"
    local target_dir="$BASE_PATH/../$BUILD_DIR/package/qca-nss/qca-nss-ecm"
    local target_patch_dir="$target_dir/patches"

    [[ -s "$source_patch" && -s "$target_dir/Makefile" ]] || {
        echo "Missing local ECM compatibility patch or upstream qca-nss-ecm package." >&2
        return 1
    }

    mkdir -p "$target_patch_dir"
    cp -f "$source_patch" "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch"

    grep -q 'nf_conntrack_unregister_notifier(&init_net, &ecm_conntrack_notifier)' "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch" || {
        echo "Linux 6.18 ECM notifier unregister compatibility patch is incomplete." >&2
        return 1
    }
    grep -q 'struct notifier_block ecm_conntrack_notifier' "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch" || {
        echo "Linux 6.18 ECM notifier_block conversion is missing." >&2
        return 1
    }

    echo "Installed local qca-nss-ecm Linux 6.18 notifier patch into the upstream package patch series."
}

restore_native_fullcone_package() {
    local source_makefile="$BASE_PATH/packages/fullconenat-nft/Makefile"
    local source_patch_dir="$BASE_PATH/packages/fullconenat-nft/patches"
    local target_dir="$BASE_PATH/../$BUILD_DIR/package/network/utils/fullconenat-nft"

    if [ ! -s "$source_makefile" ]; then
        echo "Missing restored upstream nft-fullcone package definition: $source_makefile" >&2
        return 1
    fi
    if [ ! -s "$source_patch_dir/100-kernel-6.12-nft-validate-signature.patch" ]; then
        echo "Missing Linux 6.12+ nftables validate callback compatibility patch." >&2
        return 1
    fi

    mkdir -p "$target_dir"
    cp -f "$source_makefile" "$target_dir/Makefile"
    rm -rf "$target_dir/patches"
    mkdir -p "$target_dir/patches"
    cp -f "$source_patch_dir/"*.patch "$target_dir/patches/"
    grep -qx '  DEPENDS:=+kmod-nft-nat' "$target_dir/Makefile" || {
        echo "Unexpected nft-fullcone dependency definition; refusing to continue." >&2
        return 1
    }
    grep -q 'CONFIG_NFT_FULLCONE' "$target_dir/Makefile" || {
        echo "nft-fullcone package is missing its out-of-tree Kconfig marker." >&2
        return 1
    }
    grep -qx 'CONFIG_NFT_FULLCONE=m' "$target_dir/Makefile" || {
        echo "nft-fullcone package is missing CONFIG_NFT_FULLCONE=m for non-empty APK packaging." >&2
        return 1
    }
    grep -q 'nft_fullcone_validate' "$target_dir/patches/100-kernel-6.12-nft-validate-signature.patch" || {
        echo "Linux nftables validate callback compatibility patch is malformed." >&2
        return 1
    }
    echo "Restored native nft-fullcone package with Linux 6.12+ validate callback compatibility patch."
}

"$BASE_PATH/scripts/update.sh" "$REPO_URL" "$REPO_BRANCH" "$BUILD_DIR" "$COMMIT_HASH"

if [[ "$Build_Variant" == "docker" ]]; then
    DOCKERMAN_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/luci/luci-app-dockerman/Makefile"
    DOCKERD_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/dockerd/Makefile"
    CONTAINERD_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/containerd/Makefile"
    RUNC_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/runc/Makefile"
    DOCKER_COMPOSE_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/docker-compose/Makefile"

    for makefile in "$DOCKERMAN_MK" "$DOCKERD_MK" "$CONTAINERD_MK" "$RUNC_MK" "$DOCKER_COMPOSE_MK"; do
        [[ -s "$makefile" ]] || {
            echo "Missing official Docker package Makefile: $makefile" >&2
            exit 1
        }
    done
    if [[ -e "$BASE_PATH/../$BUILD_DIR/package/feeds/openwrt_packages/luci-app-dockerman" ]]; then
        echo "Duplicate third-party Dockerman package was linked; only official ImmortalWrt LuCI feed is allowed." >&2
        exit 1
    fi
    for dep in +docker +dockerd +docker-compose +ttyd +ucode-mod-socket; do
        grep -Fq "$dep" "$DOCKERMAN_MK" || {
            echo "Official Dockerman package is missing expected dependency $dep." >&2
            exit 1
        }
    done
    for dep in +ca-certificates +containerd +iptables +iptables-mod-extra +IPV6:ip6tables +IPV6:kmod-ipt-nat6 +KERNEL_SECCOMP:libseccomp +kmod-ipt-nat +kmod-ipt-physdev +kmod-nf-ipvs +kmod-veth +tini +uci-firewall; do
        grep -Fq "$dep" "$DOCKERD_MK" || {
            echo "Docker daemon package is missing expected dependency $dep." >&2
            exit 1
        }
    done
    grep -Fq '+btrfs-progs' "$CONTAINERD_MK" || {
        echo "containerd package is missing its btrfs-progs runtime dependency." >&2
        exit 1
    }
    grep -Fq '+runc' "$CONTAINERD_MK" || {
        echo "containerd package is missing its runc runtime dependency." >&2
        exit 1
    }
    grep -Fq 'KERNEL_SECCOMP_FILTER:libseccomp' "$RUNC_MK" || {
        echo "runc package is missing its conditional libseccomp dependency." >&2
        exit 1
    }
    grep -Fq '+docker' "$DOCKER_COMPOSE_MK" || {
        echo "docker-compose package is missing its Docker CLI dependency." >&2
        exit 1
    }
    echo "Official Dockerman, Docker daemon, containerd, runc and Compose dependency metadata verified."
fi

install_qca_nss_ecm_compat_patch
restore_native_fullcone_package
remove_virtual_network_device_defaults
install_virtual_device_cleanup_service
fix_nss_disabled_feature_detection

apply_config
fix_netfilter_kmod_clash
configure_nginx_webserver

# Modify kernel size to 12MB for ipq60xx devices
modify_kernel_size() {
    local ipq60xx_mk_path="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/image/ipq60xx.mk"
    
    if [ -f "$ipq60xx_mk_path" ]; then
        # Change KERNEL_SIZE from 6144k to 12288k for link_nn6000 devices
        if ! sed -n '/link_nn6000-common/,/endef/p' "$ipq60xx_mk_path" | grep -q 'KERNEL_SIZE := 12288k'; then
            sed -i '/link_nn6000-common/,/endef/{s/KERNEL_SIZE := 6144k/KERNEL_SIZE := 12288k/g}' "$ipq60xx_mk_path"
        fi
        if ! sed -n '/link_nn6000-common/,/endef/p' "$ipq60xx_mk_path" | grep -q 'KERNEL_SIZE := 12288k'; then
            echo "Error: failed to set Link NN6000 kernel size to 12288k." >&2
            return 1
        fi
        echo "Verified KERNEL_SIZE=12288k (12 MiB) for link_nn6000 devices"
    fi
}

modify_kernel_size

cd "$BASE_PATH/../$BUILD_DIR"
make defconfig
enforce_builtin_nss_ecm_selection
verify_nginx_webserver_config
verify_wifi_packages_config
verify_core_firmware_packages
verify_no_docker_and_modular_packages
verify_no_optional_plugins
verify_no_bonding_package
verify_virtual_interface_packages
verify_ipv6_packages_config
verify_flow_offloading_defaults
verify_kernel_partition_size
verify_native_fullcone

# Validate all selected patch series before starting the full build.
make target/linux/prepare
# target/linux/prepare only unpacks and patches the kernel source; it does not
# generate the resolved kernel .config. Run the target's oldconfig rule first.
make -j1 V=s kernel_oldconfig
verify_core_kernel_filesystems
verify_docker_kernel_config
verify_virtual_interface_kernel_config
make package/libs/libnftnl/prepare
make package/network/utils/nftables/prepare
make package/network/config/firewall4/prepare

if [[ "$Build_Variant" == "docker" ]]; then
    # Prepare Docker's full runtime/UI dependency chain before the long world build.
    for package_target in \
        package/feeds/packages/docker \
        package/feeds/packages/dockerd \
        package/feeds/packages/containerd \
        package/feeds/packages/runc \
        package/feeds/packages/docker-compose \
        package/feeds/packages/ttyd \
        package/feeds/packages/tini \
        package/feeds/packages/btrfs-progs \
        package/feeds/packages/libseccomp \
        package/feeds/luci/luci-app-dockerman \
        package/utils/ucode \
        package/network/utils/iptables \
        package/system/procd; do
        if [[ ! -s "$package_target/Makefile" ]]; then
            echo "Docker dependency Makefile missing before prepare: $package_target" >&2
            exit 1
        fi
        make "$package_target/prepare"
    done

    PROCD_EARLY=$(find "$BASE_PATH/../$BUILD_DIR/build_dir" -type f -path '*/procd-*/initd/early.c' -print -quit)
    if [[ -z "$PROCD_EARLY" ]] || ! grep -Fq 'mount("cgroup2", "/sys/fs/cgroup"' "$PROCD_EARLY"; then
        echo "Upstream procd does not provide the expected cgroup2 mount; Docker cgroup setup is not verified." >&2
        exit 1
    fi
    echo "Verified procd mounts cgroup2 at /sys/fs/cgroup; legacy cgroupfs-mount package is not required."
fi

# Prepare every user-requested built-in app and optional APK package before
# allowing the full image build to start. These are the actual selected feed
# paths for the pinned ImmortalWrt feed layout.
for package_target in \
    package/luci-app-openclash \
    package/luci-app-diskman \
    package/feeds/openwrt_packages/luci-app-quickfile \
    package/feeds/openwrt_packages/quickfile \
    package/feeds/luci/luci-app-vlmcsd \
    package/feeds/packages/vlmcsd \
    package/feeds/luci/luci-app-pbr \
    package/feeds/packages/pbr \
    package/feeds/luci/luci-app-upnp \
    package/feeds/packages/miniupnpd \
    package/feeds/luci/luci-app-sqm \
    package/feeds/packages/sqm-scripts \
    package/network/utils/wireguard-tools; do
    if [[ ! -s "$package_target/Makefile" ]]; then
        echo "Required package Makefile missing before prepare: $package_target" >&2
        exit 1
    fi
    make "$package_target/prepare"
done

if [[ $Build_Mod == "debug" ]]; then
    exit 0
fi

TARGET_DIR="$BASE_PATH/../$BUILD_DIR/bin/targets"
if [[ -d $TARGET_DIR ]]; then
    find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec rm -f {} +
fi

make download -j$(($(nproc) * 2))
make -j$(($(nproc) + 1)) || make -j1 V=s

# Verify the image manifest matches the requested firmware variant.
while IFS= read -r manifest; do
    if grep -Eiq '^(kmod-dummy|kmod-gre6|kmod-qca-nss-drv-gre|kmod-qca-nss-drv-eogremgr|kmod-qca-nss-drv-lag-mgr|kmod-bonding)[[:space:]]' "$manifest"; then
        echo "Forbidden Dummy/GRE/bonding package found in image manifest: $manifest" >&2
        exit 1
    fi
    if [[ "$Build_Variant" == "standard" ]] && grep -Eiq '^(docker|dockerd|containerd|runc|luci-app-dockerman)[[:space:]]' "$manifest"; then
        echo "Docker package found in standard firmware manifest: $manifest" >&2
        exit 1
    fi
    if [[ "$Build_Variant" == "docker" ]]; then
        for pkg in docker dockerd containerd runc docker-compose ttyd ucode-mod-socket \
            luci-app-dockerman ca-certificates btrfs-progs libseccomp tini firewall4 \
            iptables-nft ip6tables-nft xtables-nft kmod-nft-compat kmod-ipt-core \
            libnftnl libiptext libiptext6 libiptext-nft libxtables iptables-mod-extra \
            kmod-ip6tables kmod-ipt-nat6 kmod-nf-conntrack kmod-nf-nat kmod-br-netfilter kmod-veth kmod-ipt-conntrack kmod-ipt-extra \
            kmod-ipt-nat kmod-ipt-physdev kmod-nf-ipvs kmod-ipt-ipopt; do
            grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
                echo "Docker firmware manifest is missing required dependency $pkg: $manifest" >&2
                exit 1
            }
        done
        if grep -Eiq '^kmod-dummy[[:space:]]' "$manifest"; then
            echo "Forbidden kmod-dummy found in Docker firmware manifest: $manifest" >&2
            exit 1
        fi
        if grep -Eiq '^(iptables-zz-legacy|xtables-legacy|ip6tables-zz-legacy)[[:space:]]' "$manifest"; then
            echo "Legacy iptables package conflicts with the firewall4/nftables design: $manifest" >&2
            exit 1
        fi
    fi
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# Verify requested built-in apps are in the image and optional apps remain APK-only.
while IFS= read -r manifest; do
    for pkg in luci-app-openclash luci-app-diskman luci-app-quickfile vlmcsd luci-app-vlmcsd; do
        grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
            echo "Requested built-in package is missing from image manifest: $pkg ($manifest)" >&2
            exit 1
        }
    done
    for pkg in pbr luci-app-pbr miniupnpd-nftables luci-app-upnp sqm-scripts luci-app-sqm wireguard-tools luci-proto-wireguard; do
        if grep -Eiq "^$pkg[[:space:]]" "$manifest"; then
            echo "Optional package must remain a standalone APK, not enter the firmware image: $pkg ($manifest)" >&2
            exit 1
        fi
    done
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# NSS and PPPoE datapath components must be present in the final image.
while IFS= read -r manifest; do
    for pkg in kmod-qca-nss-drv kmod-qca-nss-ecm kmod-qca-nss-dp kmod-qca-ssdk \
        kmod-qca-nss-crypto \
        ppp ppp-mod-pppoe kmod-ppp kmod-pppox kmod-pppoe; do
        grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
            echo "Required NSS/PPPoE package is missing from image manifest: $pkg ($manifest)" >&2
            exit 1
        }
    done
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# Keep upstream ImmortalWrt filenames and append the build date before the extension.
FIRMWARE_DIR="$BASE_PATH/../firmware"
mkdir -p "$FIRMWARE_DIR"
find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec sh -c '
    build_date="$1"; outdir="$2"; shift 2
    for file do
        base="$(basename "$file")"
        case "$base" in
            *.rootfs.tar.gz) dated="${base%.rootfs.tar.gz}-${build_date}.rootfs.tar.gz" ;;
            *.efi.img.gz) dated="${base%.efi.img.gz}-${build_date}.efi.img.gz" ;;
            *)
                ext="${base##*.}"
                stem="${base%.*}"
                if [ "$stem" = "$base" ]; then
                    dated="$base-$build_date"
                else
                    dated="$stem-$build_date.$ext"
                fi
                ;;
        esac
        cp -f "$file" "$outdir/$dated"
    done
' sh "$BUILD_DATE" "$FIRMWARE_DIR" {} +
if find "$FIRMWARE_DIR" -maxdepth 1 -type f -iname '*nowifi*' | grep -q .; then
    echo "Error: NoWiFi artifact detected in firmware output." >&2
    exit 1
fi

# Preserve the complete package feed output as a separate installable APK archive.
PACKAGE_DIR="$BASE_PATH/../$BUILD_DIR/bin/packages"
if [[ ! -d "$PACKAGE_DIR" ]] || ! find "$PACKAGE_DIR" -type f -name '*.apk' -print -quit | grep -q .; then
    echo "Error: package build output is missing; refusing to publish an incomplete firmware release." >&2
    exit 1
fi
PACKAGE_ARCHIVE="immortalwrt-qualcommax-ipq60xx-$BUILD_DATE-packages.tar.gz"
tar -czf "$FIRMWARE_DIR/$PACKAGE_ARCHIVE" -C "$BASE_PATH/../$BUILD_DIR/bin" packages
test -s "$FIRMWARE_DIR/$PACKAGE_ARCHIVE"

echo "Wi-Fi-enabled $Build_Variant firmware copied to: $FIRMWARE_DIR"
 "$config_path"; then
        echo "Unrequested bonding/LAG package is selected: kmod-bonding" >&2
        echo "Resolved NSS LAG/bonding configuration:" >&2
        for key in CONFIG_NSS_DRV_LAG_ENABLE CONFIG_PACKAGE_kmod-qca-nss-drv-lag-mgr CONFIG_PACKAGE_kmod-bonding CONFIG_BONDING; do
            grep -E "^\${key}=" "$config_path" >&2 || true
            grep -E "^# \${key} is not set$" "$config_path" >&2 || true
        done
        if [[ -s tmp/.packageinfo ]]; then
            grep -F -A 35 -m 1 "Package: kmod-bonding" tmp/.packageinfo >&2 || true
        fi
        return 1
    fi
    echo "Unrequested bonding/LAG package is excluded."
}
verify_no_optional_plugins() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local pkg
    local -a excluded_plugins=(
        luci-app-store luci-app-istorex taskd luci-lib-taskd luci-lib-xterm luci-lib-ipkg
        luci-app-quickstart luci-app-lucky luci-app-oaf luci-app-adguardhome
        luci-app-passwall luci-app-passwall2 luci-app-homeproxy luci-app-v2raya
        luci-app-zerotier luci-app-easytier luci-app-tailscale luci-app-smartdns
        luci-app-autoreboot luci-theme-argon luci-app-argon-config luci-app-ttyd
    )
    # Dockerman requires the ttyd backend; only the Docker variant may select it.
    if [[ "$Build_Variant" != "docker" ]]; then
        excluded_plugins+=(ttyd)
    fi
    for pkg in "${excluded_plugins[@]}"; do
        grep -Eq "^CONFIG_PACKAGE_${pkg}=(y|m)$" "$config_path" && { echo "Excluded plugin selected: ${pkg}" >&2; return 1; }
    done
    for spec in \
        luci-app-openclash=y luci-app-diskman=y luci-app-quickfile=y vlmcsd=y luci-app-vlmcsd=y \
        pbr=m luci-app-pbr=m miniupnpd-nftables=m luci-app-upnp=m sqm-scripts=m luci-app-sqm=m \
        wireguard-tools=m luci-proto-wireguard=m igmpproxy=m omcproxy=m udpxy=m; do
        pkg="${spec%%=*}"
        expected="${spec#*=}"
        grep -qx "CONFIG_PACKAGE_${pkg}=${expected}" "$config_path" || { echo "Requested package missing/wrong: ${pkg}=${expected}" >&2; return 1; }
    done
    echo "Requested plugin selection and explicit exclusions verified."
}
verify_wifi_packages_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package
    for package in kmod-ath kmod-ath11k kmod-ath11k-ahb ath11k-firmware-ipq6018-ddwrt ath11k-firmware-qcn9074-ddwrt; do
        if ! grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Error: required Wi-Fi driver/firmware package is missing after defconfig: $package" >&2
            return 1
        fi
    done
    echo "Wi-Fi driver and firmware package checks passed."
}

verify_kernel_partition_size() {
    local image_mk="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/image/ipq60xx.mk"
    [ -f "$image_mk" ] || { echo "Missing target image definition: $image_mk" >&2; return 1; }
    sed -n '/link_nn6000-common/,/endef/p' "$image_mk" | grep -q 'KERNEL_SIZE := 12288k' || {
        echo "Error: Link NN6000 kernel partition must be 12288k (12 MiB)." >&2
        return 1
    }
    echo "Link NN6000 kernel partition verified: 12288k (12 MiB)."
}

verify_ipv6_packages_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    grep -q '^CONFIG_IPV6=y$' "$config_path" || {
        echo "IPv6 kernel protocol stack is not enabled." >&2
        return 1
    }

    for package in kmod-nf-nat6 kmod-nf-log6 kmod-nf-reject6; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required IPv6 base package is missing: ${package}" >&2
            return 1
        }
    done

    for package in kmod-nf-ipt6 kmod-ip6tables kmod-ip6tables-extra kmod-ip6-tunnel kmod-sit kmod-fou kmod-fou6 kmod-ipsec6 kmod-ip6-vti kmod-xfrm-interface; do
        if grep -q "^CONFIG_PACKAGE_${package}=m$" "$config_path"; then
            echo "Optional IPv6 APK module selected: ${package}"
        elif grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Optional IPv6 support resolved as built-in by Kconfig: ${package}"
        else
            echo "Optional IPv6 module not selected by defconfig; skipping without disabling IPv6 core: ${package}"
        fi
    done

    echo "IPv6 base packages verified; available optional modules remain ABI-matched APKs."
}

verify_flow_offloading_defaults() {
    local settings_script="$BASE_PATH/patches/991_custom_settings"
    grep -q 'flow_offloading=1' "$settings_script" || {
        echo "nftables software flow offloading default is missing." >&2
        return 1
    }
    if grep -q 'flow_offloading_hw=' "$settings_script"; then
        echo "Do not force the hardware-offload flag before validating the Qualcomm NSS/ECM path." >&2
        return 1
    fi
    echo "Software flow offloading is enabled; the upstream hardware-offload setting is preserved."
}

verify_native_fullcone() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    for package in \
        kmod-nft-fullcone kmod-nft-nat \
        kmod-nft-offload kmod-nft-bridge kmod-nft-queue kmod-nft-netdev; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required native nftables FullCone package is missing: ${package}" >&2
            return 1
        }
    done

    if grep -Eq '^CONFIG_PACKAGE_(fullconenat-sonic|luci-app-fullconenat-sonic)=(y|m)$' "$config_path"; then
        echo "SONiC FullCone packages must not be selected with the native backend." >&2
        return 1
    fi

    echo "Native nftables FullCone package set verified."
}
apply_config() {
    \cp -f "$CONFIG_FILE" "$BASE_PATH/../$BUILD_DIR/.config"

    if [[ "$Build_Variant" == "docker" ]]; then
        local docker_overlay="$BASE_PATH/configs/docker.config"
        [ -s "$docker_overlay" ] || {
            echo "Missing Docker overlay: $docker_overlay" >&2
            return 1
        }
        cat "$docker_overlay" >> "$BASE_PATH/../$BUILD_DIR/.config"
        echo "Applied Docker firmware overlay."
    fi
}

fix_netfilter_kmod_clash() {
    local include_netfilter_mk="$BASE_PATH/../$BUILD_DIR/include/netfilter.mk"
    local netfilter_mk="$BASE_PATH/../$BUILD_DIR/package/kernel/linux/modules/netfilter.mk"

    if [ ! -f "$include_netfilter_mk" ]; then
        echo "Netfilter include file not found: $include_netfilter_mk" >&2
        return 1
    fi

    if [ ! -f "$netfilter_mk" ]; then
        echo "Netfilter makefile not found: $netfilter_mk" >&2
        return 1
    fi

    if grep -q 'CONFIG_IP_NF_IPTABLES_LEGACY, $(P_V4)ip_tables, ge 6.12' "$include_netfilter_mk" && \
       grep -q 'CONFIG_IP6_NF_IPTABLES_LEGACY, $(P_V6)ip6_tables, ge 6.12' "$include_netfilter_mk" && \
       grep -q 'DEPENDS:=+(!(LINUX_6_12||LINUX_6_18)):kmod-iptables' "$netfilter_mk"; then
        echo "Netfilter kmod clash workaround already applied"
        return 0
    fi

    if grep -q '$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables),))' "$include_netfilter_mk"; then
        echo "Updating NF_IPT mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables),))@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables, lt 6.12),))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables, lt 6\.12)/a$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES_LEGACY, $(P_V4)ip_tables, ge 6.12),))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET)))' "$include_netfilter_mk"; then
        echo "Updating IPT_CORE userland mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET)))@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, lt 6.12)))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, lt 6\.12))/a$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES_LEGACY, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, ge 6.12)))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables),))' "$include_netfilter_mk"; then
        echo "Updating NF_IPT6 mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables),))@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables, lt 6.12),))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables, lt 6\.12)/a$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES_LEGACY, $(P_V6)ip6_tables, ge 6.12),))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6)))' "$include_netfilter_mk"; then
        echo "Updating IPT_IPV6 userland mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6)))@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6, lt 6.12)))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP6_NF_IPTABLES, ip6t_icmp6, lt 6\.12))/a$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES_LEGACY, ip6t_icmp6, ge 6.12)))' "$include_netfilter_mk"
    fi

    if grep -q 'DEPENDS:=+!LINUX_6_12:kmod-iptables' "$netfilter_mk"; then
        echo "Applying netfilter kmod clash workaround for Linux 6.12/6.18..."
        sed -i 's/DEPENDS:=+!LINUX_6_12:kmod-iptables/DEPENDS:=+(!(LINUX_6_12||LINUX_6_18)):kmod-iptables/' "$netfilter_mk"
        return 0
    fi

    echo "Netfilter kmod clash workaround applied successfully"
}

install_qca_nss_ecm_compat_patch() {
    local source_patch="$BASE_PATH/packages/qca-nss-ecm/patches/016-compat-conntrack-notifier-linux-6.18.patch"
    local target_dir="$BASE_PATH/../$BUILD_DIR/package/qca-nss/qca-nss-ecm"
    local target_patch_dir="$target_dir/patches"

    [[ -s "$source_patch" && -s "$target_dir/Makefile" ]] || {
        echo "Missing local ECM compatibility patch or upstream qca-nss-ecm package." >&2
        return 1
    }

    mkdir -p "$target_patch_dir"
    cp -f "$source_patch" "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch"

    grep -q 'nf_conntrack_unregister_notifier(&init_net, &ecm_conntrack_notifier)' "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch" || {
        echo "Linux 6.18 ECM notifier unregister compatibility patch is incomplete." >&2
        return 1
    }
    grep -q 'struct notifier_block ecm_conntrack_notifier' "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch" || {
        echo "Linux 6.18 ECM notifier_block conversion is missing." >&2
        return 1
    }

    echo "Installed local qca-nss-ecm Linux 6.18 notifier patch into the upstream package patch series."
}

restore_native_fullcone_package() {
    local source_makefile="$BASE_PATH/packages/fullconenat-nft/Makefile"
    local source_patch_dir="$BASE_PATH/packages/fullconenat-nft/patches"
    local target_dir="$BASE_PATH/../$BUILD_DIR/package/network/utils/fullconenat-nft"

    if [ ! -s "$source_makefile" ]; then
        echo "Missing restored upstream nft-fullcone package definition: $source_makefile" >&2
        return 1
    fi
    if [ ! -s "$source_patch_dir/100-kernel-6.12-nft-validate-signature.patch" ]; then
        echo "Missing Linux 6.12+ nftables validate callback compatibility patch." >&2
        return 1
    fi

    mkdir -p "$target_dir"
    cp -f "$source_makefile" "$target_dir/Makefile"
    rm -rf "$target_dir/patches"
    mkdir -p "$target_dir/patches"
    cp -f "$source_patch_dir/"*.patch "$target_dir/patches/"
    grep -qx '  DEPENDS:=+kmod-nft-nat' "$target_dir/Makefile" || {
        echo "Unexpected nft-fullcone dependency definition; refusing to continue." >&2
        return 1
    }
    grep -q 'CONFIG_NFT_FULLCONE' "$target_dir/Makefile" || {
        echo "nft-fullcone package is missing its out-of-tree Kconfig marker." >&2
        return 1
    }
    grep -qx 'CONFIG_NFT_FULLCONE=m' "$target_dir/Makefile" || {
        echo "nft-fullcone package is missing CONFIG_NFT_FULLCONE=m for non-empty APK packaging." >&2
        return 1
    }
    grep -q 'nft_fullcone_validate' "$target_dir/patches/100-kernel-6.12-nft-validate-signature.patch" || {
        echo "Linux nftables validate callback compatibility patch is malformed." >&2
        return 1
    }
    echo "Restored native nft-fullcone package with Linux 6.12+ validate callback compatibility patch."
}

"$BASE_PATH/scripts/update.sh" "$REPO_URL" "$REPO_BRANCH" "$BUILD_DIR" "$COMMIT_HASH"

if [[ "$Build_Variant" == "docker" ]]; then
    DOCKERMAN_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/luci/luci-app-dockerman/Makefile"
    DOCKERD_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/dockerd/Makefile"
    CONTAINERD_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/containerd/Makefile"
    RUNC_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/runc/Makefile"
    DOCKER_COMPOSE_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/docker-compose/Makefile"

    for makefile in "$DOCKERMAN_MK" "$DOCKERD_MK" "$CONTAINERD_MK" "$RUNC_MK" "$DOCKER_COMPOSE_MK"; do
        [[ -s "$makefile" ]] || {
            echo "Missing official Docker package Makefile: $makefile" >&2
            exit 1
        }
    done
    if [[ -e "$BASE_PATH/../$BUILD_DIR/package/feeds/openwrt_packages/luci-app-dockerman" ]]; then
        echo "Duplicate third-party Dockerman package was linked; only official ImmortalWrt LuCI feed is allowed." >&2
        exit 1
    fi
    for dep in +docker +dockerd +docker-compose +ttyd +ucode-mod-socket; do
        grep -Fq "$dep" "$DOCKERMAN_MK" || {
            echo "Official Dockerman package is missing expected dependency $dep." >&2
            exit 1
        }
    done
    for dep in +ca-certificates +containerd +iptables +iptables-mod-extra +IPV6:ip6tables +IPV6:kmod-ipt-nat6 +KERNEL_SECCOMP:libseccomp +kmod-ipt-nat +kmod-ipt-physdev +kmod-nf-ipvs +kmod-veth +tini +uci-firewall; do
        grep -Fq "$dep" "$DOCKERD_MK" || {
            echo "Docker daemon package is missing expected dependency $dep." >&2
            exit 1
        }
    done
    grep -Fq '+btrfs-progs' "$CONTAINERD_MK" || {
        echo "containerd package is missing its btrfs-progs runtime dependency." >&2
        exit 1
    }
    grep -Fq '+runc' "$CONTAINERD_MK" || {
        echo "containerd package is missing its runc runtime dependency." >&2
        exit 1
    }
    grep -Fq 'KERNEL_SECCOMP_FILTER:libseccomp' "$RUNC_MK" || {
        echo "runc package is missing its conditional libseccomp dependency." >&2
        exit 1
    }
    grep -Fq '+docker' "$DOCKER_COMPOSE_MK" || {
        echo "docker-compose package is missing its Docker CLI dependency." >&2
        exit 1
    }
    echo "Official Dockerman, Docker daemon, containerd, runc and Compose dependency metadata verified."
fi

install_qca_nss_ecm_compat_patch
restore_native_fullcone_package
remove_virtual_network_device_defaults
install_virtual_device_cleanup_service
fix_nss_disabled_feature_detection

apply_config
fix_netfilter_kmod_clash
configure_nginx_webserver

# Modify kernel size to 12MB for ipq60xx devices
modify_kernel_size() {
    local ipq60xx_mk_path="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/image/ipq60xx.mk"
    
    if [ -f "$ipq60xx_mk_path" ]; then
        # Change KERNEL_SIZE from 6144k to 12288k for link_nn6000 devices
        if ! sed -n '/link_nn6000-common/,/endef/p' "$ipq60xx_mk_path" | grep -q 'KERNEL_SIZE := 12288k'; then
            sed -i '/link_nn6000-common/,/endef/{s/KERNEL_SIZE := 6144k/KERNEL_SIZE := 12288k/g}' "$ipq60xx_mk_path"
        fi
        if ! sed -n '/link_nn6000-common/,/endef/p' "$ipq60xx_mk_path" | grep -q 'KERNEL_SIZE := 12288k'; then
            echo "Error: failed to set Link NN6000 kernel size to 12288k." >&2
            return 1
        fi
        echo "Verified KERNEL_SIZE=12288k (12 MiB) for link_nn6000 devices"
    fi
}

modify_kernel_size

cd "$BASE_PATH/../$BUILD_DIR"
make defconfig
enforce_builtin_nss_ecm_selection
verify_nginx_webserver_config
verify_wifi_packages_config
verify_core_firmware_packages
verify_no_docker_and_modular_packages
verify_no_optional_plugins
verify_no_bonding_package
verify_virtual_interface_packages
verify_ipv6_packages_config
verify_flow_offloading_defaults
verify_kernel_partition_size
verify_native_fullcone

# Validate all selected patch series before starting the full build.
make target/linux/prepare
# target/linux/prepare only unpacks and patches the kernel source; it does not
# generate the resolved kernel .config. Run the target's oldconfig rule first.
make -j1 V=s kernel_oldconfig
verify_core_kernel_filesystems
verify_docker_kernel_config
verify_virtual_interface_kernel_config
make package/libs/libnftnl/prepare
make package/network/utils/nftables/prepare
make package/network/config/firewall4/prepare

if [[ "$Build_Variant" == "docker" ]]; then
    # Prepare Docker's full runtime/UI dependency chain before the long world build.
    for package_target in \
        package/feeds/packages/docker \
        package/feeds/packages/dockerd \
        package/feeds/packages/containerd \
        package/feeds/packages/runc \
        package/feeds/packages/docker-compose \
        package/feeds/packages/ttyd \
        package/feeds/packages/tini \
        package/feeds/packages/btrfs-progs \
        package/feeds/packages/libseccomp \
        package/feeds/luci/luci-app-dockerman \
        package/utils/ucode \
        package/network/utils/iptables \
        package/system/procd; do
        if [[ ! -s "$package_target/Makefile" ]]; then
            echo "Docker dependency Makefile missing before prepare: $package_target" >&2
            exit 1
        fi
        make "$package_target/prepare"
    done

    PROCD_EARLY=$(find "$BASE_PATH/../$BUILD_DIR/build_dir" -type f -path '*/procd-*/initd/early.c' -print -quit)
    if [[ -z "$PROCD_EARLY" ]] || ! grep -Fq 'mount("cgroup2", "/sys/fs/cgroup"' "$PROCD_EARLY"; then
        echo "Upstream procd does not provide the expected cgroup2 mount; Docker cgroup setup is not verified." >&2
        exit 1
    fi
    echo "Verified procd mounts cgroup2 at /sys/fs/cgroup; legacy cgroupfs-mount package is not required."
fi

# Prepare every user-requested built-in app and optional APK package before
# allowing the full image build to start. These are the actual selected feed
# paths for the pinned ImmortalWrt feed layout.
for package_target in \
    package/luci-app-openclash \
    package/luci-app-diskman \
    package/feeds/openwrt_packages/luci-app-quickfile \
    package/feeds/openwrt_packages/quickfile \
    package/feeds/luci/luci-app-vlmcsd \
    package/feeds/packages/vlmcsd \
    package/feeds/luci/luci-app-pbr \
    package/feeds/packages/pbr \
    package/feeds/luci/luci-app-upnp \
    package/feeds/packages/miniupnpd \
    package/feeds/luci/luci-app-sqm \
    package/feeds/packages/sqm-scripts \
    package/network/utils/wireguard-tools; do
    if [[ ! -s "$package_target/Makefile" ]]; then
        echo "Required package Makefile missing before prepare: $package_target" >&2
        exit 1
    fi
    make "$package_target/prepare"
done

if [[ $Build_Mod == "debug" ]]; then
    exit 0
fi

TARGET_DIR="$BASE_PATH/../$BUILD_DIR/bin/targets"
if [[ -d $TARGET_DIR ]]; then
    find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec rm -f {} +
fi

make download -j$(($(nproc) * 2))
make -j$(($(nproc) + 1)) || make -j1 V=s

# Verify the image manifest matches the requested firmware variant.
while IFS= read -r manifest; do
    if grep -Eiq '^(kmod-dummy|kmod-gre6|kmod-qca-nss-drv-gre|kmod-qca-nss-drv-eogremgr|kmod-qca-nss-drv-lag-mgr|kmod-bonding)[[:space:]]' "$manifest"; then
        echo "Forbidden Dummy/GRE/bonding package found in image manifest: $manifest" >&2
        exit 1
    fi
    if [[ "$Build_Variant" == "standard" ]] && grep -Eiq '^(docker|dockerd|containerd|runc|luci-app-dockerman)[[:space:]]' "$manifest"; then
        echo "Docker package found in standard firmware manifest: $manifest" >&2
        exit 1
    fi
    if [[ "$Build_Variant" == "docker" ]]; then
        for pkg in docker dockerd containerd runc docker-compose ttyd ucode-mod-socket \
            luci-app-dockerman ca-certificates btrfs-progs libseccomp tini firewall4 \
            iptables-nft ip6tables-nft xtables-nft kmod-nft-compat kmod-ipt-core \
            libnftnl libiptext libiptext6 libiptext-nft libxtables iptables-mod-extra \
            kmod-ip6tables kmod-ipt-nat6 kmod-nf-conntrack kmod-nf-nat kmod-br-netfilter kmod-veth kmod-ipt-conntrack kmod-ipt-extra \
            kmod-ipt-nat kmod-ipt-physdev kmod-nf-ipvs kmod-ipt-ipopt; do
            grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
                echo "Docker firmware manifest is missing required dependency $pkg: $manifest" >&2
                exit 1
            }
        done
        if grep -Eiq '^kmod-dummy[[:space:]]' "$manifest"; then
            echo "Forbidden kmod-dummy found in Docker firmware manifest: $manifest" >&2
            exit 1
        fi
        if grep -Eiq '^(iptables-zz-legacy|xtables-legacy|ip6tables-zz-legacy)[[:space:]]' "$manifest"; then
            echo "Legacy iptables package conflicts with the firewall4/nftables design: $manifest" >&2
            exit 1
        fi
    fi
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# Verify requested built-in apps are in the image and optional apps remain APK-only.
while IFS= read -r manifest; do
    for pkg in luci-app-openclash luci-app-diskman luci-app-quickfile vlmcsd luci-app-vlmcsd; do
        grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
            echo "Requested built-in package is missing from image manifest: $pkg ($manifest)" >&2
            exit 1
        }
    done
    for pkg in pbr luci-app-pbr miniupnpd-nftables luci-app-upnp sqm-scripts luci-app-sqm wireguard-tools luci-proto-wireguard; do
        if grep -Eiq "^$pkg[[:space:]]" "$manifest"; then
            echo "Optional package must remain a standalone APK, not enter the firmware image: $pkg ($manifest)" >&2
            exit 1
        fi
    done
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# NSS and PPPoE datapath components must be present in the final image.
while IFS= read -r manifest; do
    for pkg in kmod-qca-nss-drv kmod-qca-nss-ecm kmod-qca-nss-dp kmod-qca-ssdk \
        kmod-qca-nss-crypto \
        ppp ppp-mod-pppoe kmod-ppp kmod-pppox kmod-pppoe; do
        grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
            echo "Required NSS/PPPoE package is missing from image manifest: $pkg ($manifest)" >&2
            exit 1
        }
    done
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# Keep upstream ImmortalWrt filenames and append the build date before the extension.
FIRMWARE_DIR="$BASE_PATH/../firmware"
mkdir -p "$FIRMWARE_DIR"
find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec sh -c '
    build_date="$1"; outdir="$2"; shift 2
    for file do
        base="$(basename "$file")"
        case "$base" in
            *.rootfs.tar.gz) dated="${base%.rootfs.tar.gz}-${build_date}.rootfs.tar.gz" ;;
            *.efi.img.gz) dated="${base%.efi.img.gz}-${build_date}.efi.img.gz" ;;
            *)
                ext="${base##*.}"
                stem="${base%.*}"
                if [ "$stem" = "$base" ]; then
                    dated="$base-$build_date"
                else
                    dated="$stem-$build_date.$ext"
                fi
                ;;
        esac
        cp -f "$file" "$outdir/$dated"
    done
' sh "$BUILD_DATE" "$FIRMWARE_DIR" {} +
if find "$FIRMWARE_DIR" -maxdepth 1 -type f -iname '*nowifi*' | grep -q .; then
    echo "Error: NoWiFi artifact detected in firmware output." >&2
    exit 1
fi

# Preserve the complete package feed output as a separate installable APK archive.
PACKAGE_DIR="$BASE_PATH/../$BUILD_DIR/bin/packages"
if [[ ! -d "$PACKAGE_DIR" ]] || ! find "$PACKAGE_DIR" -type f -name '*.apk' -print -quit | grep -q .; then
    echo "Error: package build output is missing; refusing to publish an incomplete firmware release." >&2
    exit 1
fi
PACKAGE_ARCHIVE="immortalwrt-qualcommax-ipq60xx-$BUILD_DATE-packages.tar.gz"
tar -czf "$FIRMWARE_DIR/$PACKAGE_ARCHIVE" -C "$BASE_PATH/../$BUILD_DIR/bin" packages
test -s "$FIRMWARE_DIR/$PACKAGE_ARCHIVE"

echo "Wi-Fi-enabled $Build_Variant firmware copied to: $FIRMWARE_DIR"
 "$config_path"; then
        echo "Forbidden kmod-bonding package is selected; NSS LAG is not used on this device." >&2
        echo "Resolved bonding/LAG configuration:" >&2
        for key in \
            CONFIG_NSS_DRV_LAG_ENABLE \
            CONFIG_PACKAGE_kmod-qca-nss-drv-lag-mgr \
            CONFIG_PACKAGE_kmod-bonding \
            CONFIG_BONDING; do
            grep -E "^${key}=" "$config_path" >&2 || true
            grep -E "^# ${key} is not set$" "$config_path" >&2 || true
        done
        if [[ -s "$BASE_PATH/../$BUILD_DIR/tmp/.packageinfo" ]]; then
            grep -F -A 30 -m 1 "Package: kmod-bonding" \
                "$BASE_PATH/../$BUILD_DIR/tmp/.packageinfo" >&2 || true
        fi
        return 1
    fi

    echo "Forbidden kmod-bonding package is not selected."
}

verify_no_optional_plugins() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local pkg
    local -a excluded_plugins=(
        luci-app-store luci-app-istorex taskd luci-lib-taskd luci-lib-xterm luci-lib-ipkg
        luci-app-quickstart luci-app-lucky luci-app-oaf luci-app-adguardhome
        luci-app-passwall luci-app-passwall2 luci-app-homeproxy luci-app-v2raya
        luci-app-zerotier luci-app-easytier luci-app-tailscale luci-app-smartdns
        luci-app-autoreboot luci-theme-argon luci-app-argon-config luci-app-ttyd
    )
    # Dockerman requires the ttyd backend; only the Docker variant may select it.
    if [[ "$Build_Variant" != "docker" ]]; then
        excluded_plugins+=(ttyd)
    fi
    for pkg in "${excluded_plugins[@]}"; do
        grep -Eq "^CONFIG_PACKAGE_${pkg}=(y|m)$" "$config_path" && { echo "Excluded plugin selected: ${pkg}" >&2; return 1; }
    done
    for spec in \
        luci-app-openclash=y luci-app-diskman=y luci-app-quickfile=y vlmcsd=y luci-app-vlmcsd=y \
        pbr=m luci-app-pbr=m miniupnpd-nftables=m luci-app-upnp=m sqm-scripts=m luci-app-sqm=m \
        wireguard-tools=m luci-proto-wireguard=m igmpproxy=m omcproxy=m udpxy=m; do
        pkg="${spec%%=*}"
        expected="${spec#*=}"
        grep -qx "CONFIG_PACKAGE_${pkg}=${expected}" "$config_path" || { echo "Requested package missing/wrong: ${pkg}=${expected}" >&2; return 1; }
    done
    echo "Requested plugin selection and explicit exclusions verified."
}
verify_wifi_packages_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package
    for package in kmod-ath kmod-ath11k kmod-ath11k-ahb ath11k-firmware-ipq6018-ddwrt ath11k-firmware-qcn9074-ddwrt; do
        if ! grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Error: required Wi-Fi driver/firmware package is missing after defconfig: $package" >&2
            return 1
        fi
    done
    echo "Wi-Fi driver and firmware package checks passed."
}

verify_kernel_partition_size() {
    local image_mk="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/image/ipq60xx.mk"
    [ -f "$image_mk" ] || { echo "Missing target image definition: $image_mk" >&2; return 1; }
    sed -n '/link_nn6000-common/,/endef/p' "$image_mk" | grep -q 'KERNEL_SIZE := 12288k' || {
        echo "Error: Link NN6000 kernel partition must be 12288k (12 MiB)." >&2
        return 1
    }
    echo "Link NN6000 kernel partition verified: 12288k (12 MiB)."
}

verify_ipv6_packages_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    grep -q '^CONFIG_IPV6=y$' "$config_path" || {
        echo "IPv6 kernel protocol stack is not enabled." >&2
        return 1
    }

    for package in kmod-nf-nat6 kmod-nf-log6 kmod-nf-reject6; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required IPv6 base package is missing: ${package}" >&2
            return 1
        }
    done

    for package in kmod-nf-ipt6 kmod-ip6tables kmod-ip6tables-extra kmod-ip6-tunnel kmod-sit kmod-fou kmod-fou6 kmod-ipsec6 kmod-ip6-vti kmod-xfrm-interface; do
        if grep -q "^CONFIG_PACKAGE_${package}=m$" "$config_path"; then
            echo "Optional IPv6 APK module selected: ${package}"
        elif grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Optional IPv6 support resolved as built-in by Kconfig: ${package}"
        else
            echo "Optional IPv6 module not selected by defconfig; skipping without disabling IPv6 core: ${package}"
        fi
    done

    echo "IPv6 base packages verified; available optional modules remain ABI-matched APKs."
}

verify_flow_offloading_defaults() {
    local settings_script="$BASE_PATH/patches/991_custom_settings"
    grep -q 'flow_offloading=1' "$settings_script" || {
        echo "nftables software flow offloading default is missing." >&2
        return 1
    }
    if grep -q 'flow_offloading_hw=' "$settings_script"; then
        echo "Do not force the hardware-offload flag before validating the Qualcomm NSS/ECM path." >&2
        return 1
    fi
    echo "Software flow offloading is enabled; the upstream hardware-offload setting is preserved."
}

verify_native_fullcone() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    for package in \
        kmod-nft-fullcone kmod-nft-nat \
        kmod-nft-offload kmod-nft-bridge kmod-nft-queue kmod-nft-netdev; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required native nftables FullCone package is missing: ${package}" >&2
            return 1
        }
    done

    if grep -Eq '^CONFIG_PACKAGE_(fullconenat-sonic|luci-app-fullconenat-sonic)=(y|m)$' "$config_path"; then
        echo "SONiC FullCone packages must not be selected with the native backend." >&2
        return 1
    fi

    echo "Native nftables FullCone package set verified."
}
apply_config() {
    \cp -f "$CONFIG_FILE" "$BASE_PATH/../$BUILD_DIR/.config"

    if [[ "$Build_Variant" == "docker" ]]; then
        local docker_overlay="$BASE_PATH/configs/docker.config"
        [ -s "$docker_overlay" ] || {
            echo "Missing Docker overlay: $docker_overlay" >&2
            return 1
        }
        cat "$docker_overlay" >> "$BASE_PATH/../$BUILD_DIR/.config"
        echo "Applied Docker firmware overlay."
    fi
}

fix_netfilter_kmod_clash() {
    local include_netfilter_mk="$BASE_PATH/../$BUILD_DIR/include/netfilter.mk"
    local netfilter_mk="$BASE_PATH/../$BUILD_DIR/package/kernel/linux/modules/netfilter.mk"

    if [ ! -f "$include_netfilter_mk" ]; then
        echo "Netfilter include file not found: $include_netfilter_mk" >&2
        return 1
    fi

    if [ ! -f "$netfilter_mk" ]; then
        echo "Netfilter makefile not found: $netfilter_mk" >&2
        return 1
    fi

    if grep -q 'CONFIG_IP_NF_IPTABLES_LEGACY, $(P_V4)ip_tables, ge 6.12' "$include_netfilter_mk" && \
       grep -q 'CONFIG_IP6_NF_IPTABLES_LEGACY, $(P_V6)ip6_tables, ge 6.12' "$include_netfilter_mk" && \
       grep -q 'DEPENDS:=+(!(LINUX_6_12||LINUX_6_18)):kmod-iptables' "$netfilter_mk"; then
        echo "Netfilter kmod clash workaround already applied"
        return 0
    fi

    if grep -q '$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables),))' "$include_netfilter_mk"; then
        echo "Updating NF_IPT mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables),))@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables, lt 6.12),))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables, lt 6\.12)/a$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES_LEGACY, $(P_V4)ip_tables, ge 6.12),))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET)))' "$include_netfilter_mk"; then
        echo "Updating IPT_CORE userland mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET)))@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, lt 6.12)))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, lt 6\.12))/a$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES_LEGACY, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, ge 6.12)))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables),))' "$include_netfilter_mk"; then
        echo "Updating NF_IPT6 mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables),))@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables, lt 6.12),))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables, lt 6\.12)/a$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES_LEGACY, $(P_V6)ip6_tables, ge 6.12),))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6)))' "$include_netfilter_mk"; then
        echo "Updating IPT_IPV6 userland mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6)))@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6, lt 6.12)))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP6_NF_IPTABLES, ip6t_icmp6, lt 6\.12))/a$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES_LEGACY, ip6t_icmp6, ge 6.12)))' "$include_netfilter_mk"
    fi

    if grep -q 'DEPENDS:=+!LINUX_6_12:kmod-iptables' "$netfilter_mk"; then
        echo "Applying netfilter kmod clash workaround for Linux 6.12/6.18..."
        sed -i 's/DEPENDS:=+!LINUX_6_12:kmod-iptables/DEPENDS:=+(!(LINUX_6_12||LINUX_6_18)):kmod-iptables/' "$netfilter_mk"
        return 0
    fi

    echo "Netfilter kmod clash workaround applied successfully"
}

install_qca_nss_ecm_compat_patch() {
    local source_patch="$BASE_PATH/packages/qca-nss-ecm/patches/016-compat-conntrack-notifier-linux-6.18.patch"
    local target_dir="$BASE_PATH/../$BUILD_DIR/package/qca-nss/qca-nss-ecm"
    local target_patch_dir="$target_dir/patches"

    [[ -s "$source_patch" && -s "$target_dir/Makefile" ]] || {
        echo "Missing local ECM compatibility patch or upstream qca-nss-ecm package." >&2
        return 1
    }

    mkdir -p "$target_patch_dir"
    cp -f "$source_patch" "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch"

    grep -q 'nf_conntrack_unregister_notifier(&init_net, &ecm_conntrack_notifier)' "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch" || {
        echo "Linux 6.18 ECM notifier unregister compatibility patch is incomplete." >&2
        return 1
    }
    grep -q 'struct notifier_block ecm_conntrack_notifier' "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch" || {
        echo "Linux 6.18 ECM notifier_block conversion is missing." >&2
        return 1
    }

    echo "Installed local qca-nss-ecm Linux 6.18 notifier patch into the upstream package patch series."
}

restore_native_fullcone_package() {
    local source_makefile="$BASE_PATH/packages/fullconenat-nft/Makefile"
    local source_patch_dir="$BASE_PATH/packages/fullconenat-nft/patches"
    local target_dir="$BASE_PATH/../$BUILD_DIR/package/network/utils/fullconenat-nft"

    if [ ! -s "$source_makefile" ]; then
        echo "Missing restored upstream nft-fullcone package definition: $source_makefile" >&2
        return 1
    fi
    if [ ! -s "$source_patch_dir/100-kernel-6.12-nft-validate-signature.patch" ]; then
        echo "Missing Linux 6.12+ nftables validate callback compatibility patch." >&2
        return 1
    fi

    mkdir -p "$target_dir"
    cp -f "$source_makefile" "$target_dir/Makefile"
    rm -rf "$target_dir/patches"
    mkdir -p "$target_dir/patches"
    cp -f "$source_patch_dir/"*.patch "$target_dir/patches/"
    grep -qx '  DEPENDS:=+kmod-nft-nat' "$target_dir/Makefile" || {
        echo "Unexpected nft-fullcone dependency definition; refusing to continue." >&2
        return 1
    }
    grep -q 'CONFIG_NFT_FULLCONE' "$target_dir/Makefile" || {
        echo "nft-fullcone package is missing its out-of-tree Kconfig marker." >&2
        return 1
    }
    grep -qx 'CONFIG_NFT_FULLCONE=m' "$target_dir/Makefile" || {
        echo "nft-fullcone package is missing CONFIG_NFT_FULLCONE=m for non-empty APK packaging." >&2
        return 1
    }
    grep -q 'nft_fullcone_validate' "$target_dir/patches/100-kernel-6.12-nft-validate-signature.patch" || {
        echo "Linux nftables validate callback compatibility patch is malformed." >&2
        return 1
    }
    echo "Restored native nft-fullcone package with Linux 6.12+ validate callback compatibility patch."
}

"$BASE_PATH/scripts/update.sh" "$REPO_URL" "$REPO_BRANCH" "$BUILD_DIR" "$COMMIT_HASH"

if [[ "$Build_Variant" == "docker" ]]; then
    DOCKERMAN_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/luci/luci-app-dockerman/Makefile"
    DOCKERD_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/dockerd/Makefile"
    CONTAINERD_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/containerd/Makefile"
    RUNC_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/runc/Makefile"
    DOCKER_COMPOSE_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/docker-compose/Makefile"

    for makefile in "$DOCKERMAN_MK" "$DOCKERD_MK" "$CONTAINERD_MK" "$RUNC_MK" "$DOCKER_COMPOSE_MK"; do
        [[ -s "$makefile" ]] || {
            echo "Missing official Docker package Makefile: $makefile" >&2
            exit 1
        }
    done
    if [[ -e "$BASE_PATH/../$BUILD_DIR/package/feeds/openwrt_packages/luci-app-dockerman" ]]; then
        echo "Duplicate third-party Dockerman package was linked; only official ImmortalWrt LuCI feed is allowed." >&2
        exit 1
    fi
    for dep in +docker +dockerd +docker-compose +ttyd +ucode-mod-socket; do
        grep -Fq "$dep" "$DOCKERMAN_MK" || {
            echo "Official Dockerman package is missing expected dependency $dep." >&2
            exit 1
        }
    done
    for dep in +ca-certificates +containerd +iptables +iptables-mod-extra +IPV6:ip6tables +IPV6:kmod-ipt-nat6 +KERNEL_SECCOMP:libseccomp +kmod-ipt-nat +kmod-ipt-physdev +kmod-nf-ipvs +kmod-veth +tini +uci-firewall; do
        grep -Fq "$dep" "$DOCKERD_MK" || {
            echo "Docker daemon package is missing expected dependency $dep." >&2
            exit 1
        }
    done
    grep -Fq '+btrfs-progs' "$CONTAINERD_MK" || {
        echo "containerd package is missing its btrfs-progs runtime dependency." >&2
        exit 1
    }
    grep -Fq '+runc' "$CONTAINERD_MK" || {
        echo "containerd package is missing its runc runtime dependency." >&2
        exit 1
    }
    grep -Fq 'KERNEL_SECCOMP_FILTER:libseccomp' "$RUNC_MK" || {
        echo "runc package is missing its conditional libseccomp dependency." >&2
        exit 1
    }
    grep -Fq '+docker' "$DOCKER_COMPOSE_MK" || {
        echo "docker-compose package is missing its Docker CLI dependency." >&2
        exit 1
    }
    echo "Official Dockerman, Docker daemon, containerd, runc and Compose dependency metadata verified."
fi

install_qca_nss_ecm_compat_patch
restore_native_fullcone_package
remove_virtual_network_device_defaults
install_virtual_device_cleanup_service
fix_nss_disabled_feature_detection

apply_config
fix_netfilter_kmod_clash
configure_nginx_webserver

# Modify kernel size to 12MB for ipq60xx devices
modify_kernel_size() {
    local ipq60xx_mk_path="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/image/ipq60xx.mk"
    
    if [ -f "$ipq60xx_mk_path" ]; then
        # Change KERNEL_SIZE from 6144k to 12288k for link_nn6000 devices
        if ! sed -n '/link_nn6000-common/,/endef/p' "$ipq60xx_mk_path" | grep -q 'KERNEL_SIZE := 12288k'; then
            sed -i '/link_nn6000-common/,/endef/{s/KERNEL_SIZE := 6144k/KERNEL_SIZE := 12288k/g}' "$ipq60xx_mk_path"
        fi
        if ! sed -n '/link_nn6000-common/,/endef/p' "$ipq60xx_mk_path" | grep -q 'KERNEL_SIZE := 12288k'; then
            echo "Error: failed to set Link NN6000 kernel size to 12288k." >&2
            return 1
        fi
        echo "Verified KERNEL_SIZE=12288k (12 MiB) for link_nn6000 devices"
    fi
}

modify_kernel_size

cd "$BASE_PATH/../$BUILD_DIR"
make defconfig
enforce_builtin_nss_ecm_selection
verify_nginx_webserver_config
verify_wifi_packages_config
verify_core_firmware_packages
verify_no_docker_and_modular_packages
verify_no_optional_plugins
verify_no_bonding_package
verify_virtual_interface_packages
verify_ipv6_packages_config
verify_flow_offloading_defaults
verify_kernel_partition_size
verify_native_fullcone

# Validate all selected patch series before starting the full build.
make target/linux/prepare
# target/linux/prepare only unpacks and patches the kernel source; it does not
# generate the resolved kernel .config. Run the target's oldconfig rule first.
make -j1 V=s kernel_oldconfig
verify_core_kernel_filesystems
verify_docker_kernel_config
verify_virtual_interface_kernel_config
make package/libs/libnftnl/prepare
make package/network/utils/nftables/prepare
make package/network/config/firewall4/prepare

if [[ "$Build_Variant" == "docker" ]]; then
    # Prepare Docker's full runtime/UI dependency chain before the long world build.
    for package_target in \
        package/feeds/packages/docker \
        package/feeds/packages/dockerd \
        package/feeds/packages/containerd \
        package/feeds/packages/runc \
        package/feeds/packages/docker-compose \
        package/feeds/packages/ttyd \
        package/feeds/packages/tini \
        package/feeds/packages/btrfs-progs \
        package/feeds/packages/libseccomp \
        package/feeds/luci/luci-app-dockerman \
        package/utils/ucode \
        package/network/utils/iptables \
        package/system/procd; do
        if [[ ! -s "$package_target/Makefile" ]]; then
            echo "Docker dependency Makefile missing before prepare: $package_target" >&2
            exit 1
        fi
        make "$package_target/prepare"
    done

    PROCD_EARLY=$(find "$BASE_PATH/../$BUILD_DIR/build_dir" -type f -path '*/procd-*/initd/early.c' -print -quit)
    if [[ -z "$PROCD_EARLY" ]] || ! grep -Fq 'mount("cgroup2", "/sys/fs/cgroup"' "$PROCD_EARLY"; then
        echo "Upstream procd does not provide the expected cgroup2 mount; Docker cgroup setup is not verified." >&2
        exit 1
    fi
    echo "Verified procd mounts cgroup2 at /sys/fs/cgroup; legacy cgroupfs-mount package is not required."
fi

# Prepare every user-requested built-in app and optional APK package before
# allowing the full image build to start. These are the actual selected feed
# paths for the pinned ImmortalWrt feed layout.
for package_target in \
    package/luci-app-openclash \
    package/luci-app-diskman \
    package/feeds/openwrt_packages/luci-app-quickfile \
    package/feeds/openwrt_packages/quickfile \
    package/feeds/luci/luci-app-vlmcsd \
    package/feeds/packages/vlmcsd \
    package/feeds/luci/luci-app-pbr \
    package/feeds/packages/pbr \
    package/feeds/luci/luci-app-upnp \
    package/feeds/packages/miniupnpd \
    package/feeds/luci/luci-app-sqm \
    package/feeds/packages/sqm-scripts \
    package/network/utils/wireguard-tools; do
    if [[ ! -s "$package_target/Makefile" ]]; then
        echo "Required package Makefile missing before prepare: $package_target" >&2
        exit 1
    fi
    make "$package_target/prepare"
done

if [[ $Build_Mod == "debug" ]]; then
    exit 0
fi

TARGET_DIR="$BASE_PATH/../$BUILD_DIR/bin/targets"
if [[ -d $TARGET_DIR ]]; then
    find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec rm -f {} +
fi

make download -j$(($(nproc) * 2))
make -j$(($(nproc) + 1)) || make -j1 V=s

# Verify the image manifest matches the requested firmware variant.
while IFS= read -r manifest; do
    if grep -Eiq '^(kmod-dummy|kmod-gre6|kmod-qca-nss-drv-gre|kmod-qca-nss-drv-eogremgr|kmod-qca-nss-drv-lag-mgr|kmod-bonding)[[:space:]]' "$manifest"; then
        echo "Forbidden Dummy/GRE/bonding package found in image manifest: $manifest" >&2
        exit 1
    fi
    if [[ "$Build_Variant" == "standard" ]] && grep -Eiq '^(docker|dockerd|containerd|runc|luci-app-dockerman)[[:space:]]' "$manifest"; then
        echo "Docker package found in standard firmware manifest: $manifest" >&2
        exit 1
    fi
    if [[ "$Build_Variant" == "docker" ]]; then
        for pkg in docker dockerd containerd runc docker-compose ttyd ucode-mod-socket \
            luci-app-dockerman ca-certificates btrfs-progs libseccomp tini firewall4 \
            iptables-nft ip6tables-nft xtables-nft kmod-nft-compat kmod-ipt-core \
            libnftnl libiptext libiptext6 libiptext-nft libxtables iptables-mod-extra \
            kmod-ip6tables kmod-ipt-nat6 kmod-nf-conntrack kmod-nf-nat kmod-br-netfilter kmod-veth kmod-ipt-conntrack kmod-ipt-extra \
            kmod-ipt-nat kmod-ipt-physdev kmod-nf-ipvs kmod-ipt-ipopt; do
            grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
                echo "Docker firmware manifest is missing required dependency $pkg: $manifest" >&2
                exit 1
            }
        done
        if grep -Eiq '^kmod-dummy[[:space:]]' "$manifest"; then
            echo "Forbidden kmod-dummy found in Docker firmware manifest: $manifest" >&2
            exit 1
        fi
        if grep -Eiq '^(iptables-zz-legacy|xtables-legacy|ip6tables-zz-legacy)[[:space:]]' "$manifest"; then
            echo "Legacy iptables package conflicts with the firewall4/nftables design: $manifest" >&2
            exit 1
        fi
    fi
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# Verify requested built-in apps are in the image and optional apps remain APK-only.
while IFS= read -r manifest; do
    for pkg in luci-app-openclash luci-app-diskman luci-app-quickfile vlmcsd luci-app-vlmcsd; do
        grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
            echo "Requested built-in package is missing from image manifest: $pkg ($manifest)" >&2
            exit 1
        }
    done
    for pkg in pbr luci-app-pbr miniupnpd-nftables luci-app-upnp sqm-scripts luci-app-sqm wireguard-tools luci-proto-wireguard; do
        if grep -Eiq "^$pkg[[:space:]]" "$manifest"; then
            echo "Optional package must remain a standalone APK, not enter the firmware image: $pkg ($manifest)" >&2
            exit 1
        fi
    done
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# NSS and PPPoE datapath components must be present in the final image.
while IFS= read -r manifest; do
    for pkg in kmod-qca-nss-drv kmod-qca-nss-ecm kmod-qca-nss-dp kmod-qca-ssdk \
        kmod-qca-nss-crypto \
        ppp ppp-mod-pppoe kmod-ppp kmod-pppox kmod-pppoe; do
        grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
            echo "Required NSS/PPPoE package is missing from image manifest: $pkg ($manifest)" >&2
            exit 1
        }
    done
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# Keep upstream ImmortalWrt filenames and append the build date before the extension.
FIRMWARE_DIR="$BASE_PATH/../firmware"
mkdir -p "$FIRMWARE_DIR"
find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec sh -c '
    build_date="$1"; outdir="$2"; shift 2
    for file do
        base="$(basename "$file")"
        case "$base" in
            *.rootfs.tar.gz) dated="${base%.rootfs.tar.gz}-${build_date}.rootfs.tar.gz" ;;
            *.efi.img.gz) dated="${base%.efi.img.gz}-${build_date}.efi.img.gz" ;;
            *)
                ext="${base##*.}"
                stem="${base%.*}"
                if [ "$stem" = "$base" ]; then
                    dated="$base-$build_date"
                else
                    dated="$stem-$build_date.$ext"
                fi
                ;;
        esac
        cp -f "$file" "$outdir/$dated"
    done
' sh "$BUILD_DATE" "$FIRMWARE_DIR" {} +
if find "$FIRMWARE_DIR" -maxdepth 1 -type f -iname '*nowifi*' | grep -q .; then
    echo "Error: NoWiFi artifact detected in firmware output." >&2
    exit 1
fi

# Preserve the complete package feed output as a separate installable APK archive.
PACKAGE_DIR="$BASE_PATH/../$BUILD_DIR/bin/packages"
if [[ ! -d "$PACKAGE_DIR" ]] || ! find "$PACKAGE_DIR" -type f -name '*.apk' -print -quit | grep -q .; then
    echo "Error: package build output is missing; refusing to publish an incomplete firmware release." >&2
    exit 1
fi
PACKAGE_ARCHIVE="immortalwrt-qualcommax-ipq60xx-$BUILD_DATE-packages.tar.gz"
tar -czf "$FIRMWARE_DIR/$PACKAGE_ARCHIVE" -C "$BASE_PATH/../$BUILD_DIR/bin" packages
test -s "$FIRMWARE_DIR/$PACKAGE_ARCHIVE"

echo "Wi-Fi-enabled $Build_Variant firmware copied to: $FIRMWARE_DIR"
 "$config_path"; then
        echo "Unrequested bonding/LAG package is selected: kmod-bonding" >&2
        echo "Resolved NSS LAG/bonding configuration:" >&2
        for key in CONFIG_NSS_DRV_LAG_ENABLE CONFIG_PACKAGE_kmod-qca-nss-drv-lag-mgr CONFIG_PACKAGE_kmod-bonding CONFIG_BONDING; do
            grep -E "^\${key}=" "$config_path" >&2 || true
            grep -E "^# \${key} is not set$" "$config_path" >&2 || true
        done
        if [[ -s tmp/.packageinfo ]]; then
            grep -F -A 35 -m 1 "Package: kmod-bonding" tmp/.packageinfo >&2 || true
        fi
        return 1
    fi
    echo "Unrequested bonding/LAG package is excluded."
}
verify_no_optional_plugins() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local pkg
    local -a excluded_plugins=(
        luci-app-store luci-app-istorex taskd luci-lib-taskd luci-lib-xterm luci-lib-ipkg
        luci-app-quickstart luci-app-lucky luci-app-oaf luci-app-adguardhome
        luci-app-passwall luci-app-passwall2 luci-app-homeproxy luci-app-v2raya
        luci-app-zerotier luci-app-easytier luci-app-tailscale luci-app-smartdns
        luci-app-autoreboot luci-theme-argon luci-app-argon-config luci-app-ttyd
    )
    # Dockerman requires the ttyd backend; only the Docker variant may select it.
    if [[ "$Build_Variant" != "docker" ]]; then
        excluded_plugins+=(ttyd)
    fi
    for pkg in "${excluded_plugins[@]}"; do
        grep -Eq "^CONFIG_PACKAGE_${pkg}=(y|m)$" "$config_path" && { echo "Excluded plugin selected: ${pkg}" >&2; return 1; }
    done
    for spec in \
        luci-app-openclash=y luci-app-diskman=y luci-app-quickfile=y vlmcsd=y luci-app-vlmcsd=y \
        pbr=m luci-app-pbr=m miniupnpd-nftables=m luci-app-upnp=m sqm-scripts=m luci-app-sqm=m \
        wireguard-tools=m luci-proto-wireguard=m igmpproxy=m omcproxy=m udpxy=m; do
        pkg="${spec%%=*}"
        expected="${spec#*=}"
        grep -qx "CONFIG_PACKAGE_${pkg}=${expected}" "$config_path" || { echo "Requested package missing/wrong: ${pkg}=${expected}" >&2; return 1; }
    done
    echo "Requested plugin selection and explicit exclusions verified."
}
verify_wifi_packages_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package
    for package in kmod-ath kmod-ath11k kmod-ath11k-ahb ath11k-firmware-ipq6018-ddwrt ath11k-firmware-qcn9074-ddwrt; do
        if ! grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Error: required Wi-Fi driver/firmware package is missing after defconfig: $package" >&2
            return 1
        fi
    done
    echo "Wi-Fi driver and firmware package checks passed."
}

verify_kernel_partition_size() {
    local image_mk="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/image/ipq60xx.mk"
    [ -f "$image_mk" ] || { echo "Missing target image definition: $image_mk" >&2; return 1; }
    sed -n '/link_nn6000-common/,/endef/p' "$image_mk" | grep -q 'KERNEL_SIZE := 12288k' || {
        echo "Error: Link NN6000 kernel partition must be 12288k (12 MiB)." >&2
        return 1
    }
    echo "Link NN6000 kernel partition verified: 12288k (12 MiB)."
}

verify_ipv6_packages_config() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    grep -q '^CONFIG_IPV6=y$' "$config_path" || {
        echo "IPv6 kernel protocol stack is not enabled." >&2
        return 1
    }

    for package in kmod-nf-nat6 kmod-nf-log6 kmod-nf-reject6; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required IPv6 base package is missing: ${package}" >&2
            return 1
        }
    done

    for package in kmod-nf-ipt6 kmod-ip6tables kmod-ip6tables-extra kmod-ip6-tunnel kmod-sit kmod-fou kmod-fou6 kmod-ipsec6 kmod-ip6-vti kmod-xfrm-interface; do
        if grep -q "^CONFIG_PACKAGE_${package}=m$" "$config_path"; then
            echo "Optional IPv6 APK module selected: ${package}"
        elif grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path"; then
            echo "Optional IPv6 support resolved as built-in by Kconfig: ${package}"
        else
            echo "Optional IPv6 module not selected by defconfig; skipping without disabling IPv6 core: ${package}"
        fi
    done

    echo "IPv6 base packages verified; available optional modules remain ABI-matched APKs."
}

verify_flow_offloading_defaults() {
    local settings_script="$BASE_PATH/patches/991_custom_settings"
    grep -q 'flow_offloading=1' "$settings_script" || {
        echo "nftables software flow offloading default is missing." >&2
        return 1
    }
    if grep -q 'flow_offloading_hw=' "$settings_script"; then
        echo "Do not force the hardware-offload flag before validating the Qualcomm NSS/ECM path." >&2
        return 1
    fi
    echo "Software flow offloading is enabled; the upstream hardware-offload setting is preserved."
}

verify_native_fullcone() {
    local config_path="$BASE_PATH/../$BUILD_DIR/.config"
    local package

    for package in \
        kmod-nft-fullcone kmod-nft-nat \
        kmod-nft-offload kmod-nft-bridge kmod-nft-queue kmod-nft-netdev; do
        grep -q "^CONFIG_PACKAGE_${package}=y$" "$config_path" || {
            echo "Required native nftables FullCone package is missing: ${package}" >&2
            return 1
        }
    done

    if grep -Eq '^CONFIG_PACKAGE_(fullconenat-sonic|luci-app-fullconenat-sonic)=(y|m)$' "$config_path"; then
        echo "SONiC FullCone packages must not be selected with the native backend." >&2
        return 1
    fi

    echo "Native nftables FullCone package set verified."
}
apply_config() {
    \cp -f "$CONFIG_FILE" "$BASE_PATH/../$BUILD_DIR/.config"

    if [[ "$Build_Variant" == "docker" ]]; then
        local docker_overlay="$BASE_PATH/configs/docker.config"
        [ -s "$docker_overlay" ] || {
            echo "Missing Docker overlay: $docker_overlay" >&2
            return 1
        }
        cat "$docker_overlay" >> "$BASE_PATH/../$BUILD_DIR/.config"
        echo "Applied Docker firmware overlay."
    fi
}

fix_netfilter_kmod_clash() {
    local include_netfilter_mk="$BASE_PATH/../$BUILD_DIR/include/netfilter.mk"
    local netfilter_mk="$BASE_PATH/../$BUILD_DIR/package/kernel/linux/modules/netfilter.mk"

    if [ ! -f "$include_netfilter_mk" ]; then
        echo "Netfilter include file not found: $include_netfilter_mk" >&2
        return 1
    fi

    if [ ! -f "$netfilter_mk" ]; then
        echo "Netfilter makefile not found: $netfilter_mk" >&2
        return 1
    fi

    if grep -q 'CONFIG_IP_NF_IPTABLES_LEGACY, $(P_V4)ip_tables, ge 6.12' "$include_netfilter_mk" && \
       grep -q 'CONFIG_IP6_NF_IPTABLES_LEGACY, $(P_V6)ip6_tables, ge 6.12' "$include_netfilter_mk" && \
       grep -q 'DEPENDS:=+(!(LINUX_6_12||LINUX_6_18)):kmod-iptables' "$netfilter_mk"; then
        echo "Netfilter kmod clash workaround already applied"
        return 0
    fi

    if grep -q '$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables),))' "$include_netfilter_mk"; then
        echo "Updating NF_IPT mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables),))@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables, lt 6.12),))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP_NF_IPTABLES, $(P_V4)ip_tables, lt 6\.12)/a$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT,CONFIG_IP_NF_IPTABLES_LEGACY, $(P_V4)ip_tables, ge 6.12),))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET)))' "$include_netfilter_mk"; then
        echo "Updating IPT_CORE userland mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET)))@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, lt 6.12)))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP_NF_IPTABLES, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, lt 6\.12))/a$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_CORE,CONFIG_IP_NF_IPTABLES_LEGACY, xt_standard ipt_icmp xt_tcp xt_udp xt_comment xt_set xt_SET, ge 6.12)))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables),))' "$include_netfilter_mk"; then
        echo "Updating NF_IPT6 mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables),))@$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables, lt 6.12),))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP6_NF_IPTABLES, $(P_V6)ip6_tables, lt 6\.12)/a$(eval $(if $(NF_KMOD),$(call nf_add,NF_IPT6,CONFIG_IP6_NF_IPTABLES_LEGACY, $(P_V6)ip6_tables, ge 6.12),))' "$include_netfilter_mk"
    fi

    if grep -q '$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6)))' "$include_netfilter_mk"; then
        echo "Updating IPT_IPV6 userland mapping for Linux 6.12/6.18..."
        sed -i 's@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6)))@$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES, ip6t_icmp6, lt 6.12)))@' "$include_netfilter_mk"
        sed -i '/CONFIG_IP6_NF_IPTABLES, ip6t_icmp6, lt 6\.12))/a$(eval $(if $(NF_KMOD),,$(call nf_add,IPT_IPV6,CONFIG_IP6_NF_IPTABLES_LEGACY, ip6t_icmp6, ge 6.12)))' "$include_netfilter_mk"
    fi

    if grep -q 'DEPENDS:=+!LINUX_6_12:kmod-iptables' "$netfilter_mk"; then
        echo "Applying netfilter kmod clash workaround for Linux 6.12/6.18..."
        sed -i 's/DEPENDS:=+!LINUX_6_12:kmod-iptables/DEPENDS:=+(!(LINUX_6_12||LINUX_6_18)):kmod-iptables/' "$netfilter_mk"
        return 0
    fi

    echo "Netfilter kmod clash workaround applied successfully"
}

install_qca_nss_ecm_compat_patch() {
    local source_patch="$BASE_PATH/packages/qca-nss-ecm/patches/016-compat-conntrack-notifier-linux-6.18.patch"
    local target_dir="$BASE_PATH/../$BUILD_DIR/package/qca-nss/qca-nss-ecm"
    local target_patch_dir="$target_dir/patches"

    [[ -s "$source_patch" && -s "$target_dir/Makefile" ]] || {
        echo "Missing local ECM compatibility patch or upstream qca-nss-ecm package." >&2
        return 1
    }

    mkdir -p "$target_patch_dir"
    cp -f "$source_patch" "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch"

    grep -q 'nf_conntrack_unregister_notifier(&init_net, &ecm_conntrack_notifier)' "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch" || {
        echo "Linux 6.18 ECM notifier unregister compatibility patch is incomplete." >&2
        return 1
    }
    grep -q 'struct notifier_block ecm_conntrack_notifier' "$target_patch_dir/016-compat-conntrack-notifier-linux-6.18.patch" || {
        echo "Linux 6.18 ECM notifier_block conversion is missing." >&2
        return 1
    }

    echo "Installed local qca-nss-ecm Linux 6.18 notifier patch into the upstream package patch series."
}

restore_native_fullcone_package() {
    local source_makefile="$BASE_PATH/packages/fullconenat-nft/Makefile"
    local source_patch_dir="$BASE_PATH/packages/fullconenat-nft/patches"
    local target_dir="$BASE_PATH/../$BUILD_DIR/package/network/utils/fullconenat-nft"

    if [ ! -s "$source_makefile" ]; then
        echo "Missing restored upstream nft-fullcone package definition: $source_makefile" >&2
        return 1
    fi
    if [ ! -s "$source_patch_dir/100-kernel-6.12-nft-validate-signature.patch" ]; then
        echo "Missing Linux 6.12+ nftables validate callback compatibility patch." >&2
        return 1
    fi

    mkdir -p "$target_dir"
    cp -f "$source_makefile" "$target_dir/Makefile"
    rm -rf "$target_dir/patches"
    mkdir -p "$target_dir/patches"
    cp -f "$source_patch_dir/"*.patch "$target_dir/patches/"
    grep -qx '  DEPENDS:=+kmod-nft-nat' "$target_dir/Makefile" || {
        echo "Unexpected nft-fullcone dependency definition; refusing to continue." >&2
        return 1
    }
    grep -q 'CONFIG_NFT_FULLCONE' "$target_dir/Makefile" || {
        echo "nft-fullcone package is missing its out-of-tree Kconfig marker." >&2
        return 1
    }
    grep -qx 'CONFIG_NFT_FULLCONE=m' "$target_dir/Makefile" || {
        echo "nft-fullcone package is missing CONFIG_NFT_FULLCONE=m for non-empty APK packaging." >&2
        return 1
    }
    grep -q 'nft_fullcone_validate' "$target_dir/patches/100-kernel-6.12-nft-validate-signature.patch" || {
        echo "Linux nftables validate callback compatibility patch is malformed." >&2
        return 1
    }
    echo "Restored native nft-fullcone package with Linux 6.12+ validate callback compatibility patch."
}

"$BASE_PATH/scripts/update.sh" "$REPO_URL" "$REPO_BRANCH" "$BUILD_DIR" "$COMMIT_HASH"

if [[ "$Build_Variant" == "docker" ]]; then
    DOCKERMAN_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/luci/luci-app-dockerman/Makefile"
    DOCKERD_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/dockerd/Makefile"
    CONTAINERD_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/containerd/Makefile"
    RUNC_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/runc/Makefile"
    DOCKER_COMPOSE_MK="$BASE_PATH/../$BUILD_DIR/package/feeds/packages/docker-compose/Makefile"

    for makefile in "$DOCKERMAN_MK" "$DOCKERD_MK" "$CONTAINERD_MK" "$RUNC_MK" "$DOCKER_COMPOSE_MK"; do
        [[ -s "$makefile" ]] || {
            echo "Missing official Docker package Makefile: $makefile" >&2
            exit 1
        }
    done
    if [[ -e "$BASE_PATH/../$BUILD_DIR/package/feeds/openwrt_packages/luci-app-dockerman" ]]; then
        echo "Duplicate third-party Dockerman package was linked; only official ImmortalWrt LuCI feed is allowed." >&2
        exit 1
    fi
    for dep in +docker +dockerd +docker-compose +ttyd +ucode-mod-socket; do
        grep -Fq "$dep" "$DOCKERMAN_MK" || {
            echo "Official Dockerman package is missing expected dependency $dep." >&2
            exit 1
        }
    done
    for dep in +ca-certificates +containerd +iptables +iptables-mod-extra +IPV6:ip6tables +IPV6:kmod-ipt-nat6 +KERNEL_SECCOMP:libseccomp +kmod-ipt-nat +kmod-ipt-physdev +kmod-nf-ipvs +kmod-veth +tini +uci-firewall; do
        grep -Fq "$dep" "$DOCKERD_MK" || {
            echo "Docker daemon package is missing expected dependency $dep." >&2
            exit 1
        }
    done
    grep -Fq '+btrfs-progs' "$CONTAINERD_MK" || {
        echo "containerd package is missing its btrfs-progs runtime dependency." >&2
        exit 1
    }
    grep -Fq '+runc' "$CONTAINERD_MK" || {
        echo "containerd package is missing its runc runtime dependency." >&2
        exit 1
    }
    grep -Fq 'KERNEL_SECCOMP_FILTER:libseccomp' "$RUNC_MK" || {
        echo "runc package is missing its conditional libseccomp dependency." >&2
        exit 1
    }
    grep -Fq '+docker' "$DOCKER_COMPOSE_MK" || {
        echo "docker-compose package is missing its Docker CLI dependency." >&2
        exit 1
    }
    echo "Official Dockerman, Docker daemon, containerd, runc and Compose dependency metadata verified."
fi

install_qca_nss_ecm_compat_patch
restore_native_fullcone_package
remove_virtual_network_device_defaults
install_virtual_device_cleanup_service
fix_nss_disabled_feature_detection

apply_config
fix_netfilter_kmod_clash
configure_nginx_webserver

# Modify kernel size to 12MB for ipq60xx devices
modify_kernel_size() {
    local ipq60xx_mk_path="$BASE_PATH/../$BUILD_DIR/target/linux/qualcommax/image/ipq60xx.mk"
    
    if [ -f "$ipq60xx_mk_path" ]; then
        # Change KERNEL_SIZE from 6144k to 12288k for link_nn6000 devices
        if ! sed -n '/link_nn6000-common/,/endef/p' "$ipq60xx_mk_path" | grep -q 'KERNEL_SIZE := 12288k'; then
            sed -i '/link_nn6000-common/,/endef/{s/KERNEL_SIZE := 6144k/KERNEL_SIZE := 12288k/g}' "$ipq60xx_mk_path"
        fi
        if ! sed -n '/link_nn6000-common/,/endef/p' "$ipq60xx_mk_path" | grep -q 'KERNEL_SIZE := 12288k'; then
            echo "Error: failed to set Link NN6000 kernel size to 12288k." >&2
            return 1
        fi
        echo "Verified KERNEL_SIZE=12288k (12 MiB) for link_nn6000 devices"
    fi
}

modify_kernel_size

cd "$BASE_PATH/../$BUILD_DIR"
make defconfig
enforce_builtin_nss_ecm_selection
verify_nginx_webserver_config
verify_wifi_packages_config
verify_core_firmware_packages
verify_no_docker_and_modular_packages
verify_no_optional_plugins
verify_no_bonding_package
verify_virtual_interface_packages
verify_ipv6_packages_config
verify_flow_offloading_defaults
verify_kernel_partition_size
verify_native_fullcone

# Validate all selected patch series before starting the full build.
make target/linux/prepare
# target/linux/prepare only unpacks and patches the kernel source; it does not
# generate the resolved kernel .config. Run the target's oldconfig rule first.
make -j1 V=s kernel_oldconfig
verify_core_kernel_filesystems
verify_docker_kernel_config
verify_virtual_interface_kernel_config
make package/libs/libnftnl/prepare
make package/network/utils/nftables/prepare
make package/network/config/firewall4/prepare

if [[ "$Build_Variant" == "docker" ]]; then
    # Prepare Docker's full runtime/UI dependency chain before the long world build.
    for package_target in \
        package/feeds/packages/docker \
        package/feeds/packages/dockerd \
        package/feeds/packages/containerd \
        package/feeds/packages/runc \
        package/feeds/packages/docker-compose \
        package/feeds/packages/ttyd \
        package/feeds/packages/tini \
        package/feeds/packages/btrfs-progs \
        package/feeds/packages/libseccomp \
        package/feeds/luci/luci-app-dockerman \
        package/utils/ucode \
        package/network/utils/iptables \
        package/system/procd; do
        if [[ ! -s "$package_target/Makefile" ]]; then
            echo "Docker dependency Makefile missing before prepare: $package_target" >&2
            exit 1
        fi
        make "$package_target/prepare"
    done

    PROCD_EARLY=$(find "$BASE_PATH/../$BUILD_DIR/build_dir" -type f -path '*/procd-*/initd/early.c' -print -quit)
    if [[ -z "$PROCD_EARLY" ]] || ! grep -Fq 'mount("cgroup2", "/sys/fs/cgroup"' "$PROCD_EARLY"; then
        echo "Upstream procd does not provide the expected cgroup2 mount; Docker cgroup setup is not verified." >&2
        exit 1
    fi
    echo "Verified procd mounts cgroup2 at /sys/fs/cgroup; legacy cgroupfs-mount package is not required."
fi

# Prepare every user-requested built-in app and optional APK package before
# allowing the full image build to start. These are the actual selected feed
# paths for the pinned ImmortalWrt feed layout.
for package_target in \
    package/luci-app-openclash \
    package/luci-app-diskman \
    package/feeds/openwrt_packages/luci-app-quickfile \
    package/feeds/openwrt_packages/quickfile \
    package/feeds/luci/luci-app-vlmcsd \
    package/feeds/packages/vlmcsd \
    package/feeds/luci/luci-app-pbr \
    package/feeds/packages/pbr \
    package/feeds/luci/luci-app-upnp \
    package/feeds/packages/miniupnpd \
    package/feeds/luci/luci-app-sqm \
    package/feeds/packages/sqm-scripts \
    package/network/utils/wireguard-tools; do
    if [[ ! -s "$package_target/Makefile" ]]; then
        echo "Required package Makefile missing before prepare: $package_target" >&2
        exit 1
    fi
    make "$package_target/prepare"
done

if [[ $Build_Mod == "debug" ]]; then
    exit 0
fi

TARGET_DIR="$BASE_PATH/../$BUILD_DIR/bin/targets"
if [[ -d $TARGET_DIR ]]; then
    find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec rm -f {} +
fi

make download -j$(($(nproc) * 2))
make -j$(($(nproc) + 1)) || make -j1 V=s

# Verify the image manifest matches the requested firmware variant.
while IFS= read -r manifest; do
    if grep -Eiq '^(kmod-dummy|kmod-gre6|kmod-qca-nss-drv-gre|kmod-qca-nss-drv-eogremgr|kmod-qca-nss-drv-lag-mgr|kmod-bonding)[[:space:]]' "$manifest"; then
        echo "Forbidden Dummy/GRE/bonding package found in image manifest: $manifest" >&2
        exit 1
    fi
    if [[ "$Build_Variant" == "standard" ]] && grep -Eiq '^(docker|dockerd|containerd|runc|luci-app-dockerman)[[:space:]]' "$manifest"; then
        echo "Docker package found in standard firmware manifest: $manifest" >&2
        exit 1
    fi
    if [[ "$Build_Variant" == "docker" ]]; then
        for pkg in docker dockerd containerd runc docker-compose ttyd ucode-mod-socket \
            luci-app-dockerman ca-certificates btrfs-progs libseccomp tini firewall4 \
            iptables-nft ip6tables-nft xtables-nft kmod-nft-compat kmod-ipt-core \
            libnftnl libiptext libiptext6 libiptext-nft libxtables iptables-mod-extra \
            kmod-ip6tables kmod-ipt-nat6 kmod-nf-conntrack kmod-nf-nat kmod-br-netfilter kmod-veth kmod-ipt-conntrack kmod-ipt-extra \
            kmod-ipt-nat kmod-ipt-physdev kmod-nf-ipvs kmod-ipt-ipopt; do
            grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
                echo "Docker firmware manifest is missing required dependency $pkg: $manifest" >&2
                exit 1
            }
        done
        if grep -Eiq '^kmod-dummy[[:space:]]' "$manifest"; then
            echo "Forbidden kmod-dummy found in Docker firmware manifest: $manifest" >&2
            exit 1
        fi
        if grep -Eiq '^(iptables-zz-legacy|xtables-legacy|ip6tables-zz-legacy)[[:space:]]' "$manifest"; then
            echo "Legacy iptables package conflicts with the firewall4/nftables design: $manifest" >&2
            exit 1
        fi
    fi
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# Verify requested built-in apps are in the image and optional apps remain APK-only.
while IFS= read -r manifest; do
    for pkg in luci-app-openclash luci-app-diskman luci-app-quickfile vlmcsd luci-app-vlmcsd; do
        grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
            echo "Requested built-in package is missing from image manifest: $pkg ($manifest)" >&2
            exit 1
        }
    done
    for pkg in pbr luci-app-pbr miniupnpd-nftables luci-app-upnp sqm-scripts luci-app-sqm wireguard-tools luci-proto-wireguard; do
        if grep -Eiq "^$pkg[[:space:]]" "$manifest"; then
            echo "Optional package must remain a standalone APK, not enter the firmware image: $pkg ($manifest)" >&2
            exit 1
        fi
    done
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# NSS and PPPoE datapath components must be present in the final image.
while IFS= read -r manifest; do
    for pkg in kmod-qca-nss-drv kmod-qca-nss-ecm kmod-qca-nss-dp kmod-qca-ssdk \
        kmod-qca-nss-crypto \
        ppp ppp-mod-pppoe kmod-ppp kmod-pppox kmod-pppoe; do
        grep -Eiq "^$pkg[[:space:]]" "$manifest" || {
            echo "Required NSS/PPPoE package is missing from image manifest: $pkg ($manifest)" >&2
            exit 1
        }
    done
done < <(find "$TARGET_DIR" -type f -name '*.manifest')

# Keep upstream ImmortalWrt filenames and append the build date before the extension.
FIRMWARE_DIR="$BASE_PATH/../firmware"
mkdir -p "$FIRMWARE_DIR"
find "$TARGET_DIR" -type f \( -name "*.bin" -o -name "*.manifest" -o -name "*efi.img.gz" -o -name "*.itb" -o -name "*.fip" -o -name "*.ubi" -o -name "*rootfs.tar.gz" \) -exec sh -c '
    build_date="$1"; outdir="$2"; shift 2
    for file do
        base="$(basename "$file")"
        case "$base" in
            *.rootfs.tar.gz) dated="${base%.rootfs.tar.gz}-${build_date}.rootfs.tar.gz" ;;
            *.efi.img.gz) dated="${base%.efi.img.gz}-${build_date}.efi.img.gz" ;;
            *)
                ext="${base##*.}"
                stem="${base%.*}"
                if [ "$stem" = "$base" ]; then
                    dated="$base-$build_date"
                else
                    dated="$stem-$build_date.$ext"
                fi
                ;;
        esac
        cp -f "$file" "$outdir/$dated"
    done
' sh "$BUILD_DATE" "$FIRMWARE_DIR" {} +
if find "$FIRMWARE_DIR" -maxdepth 1 -type f -iname '*nowifi*' | grep -q .; then
    echo "Error: NoWiFi artifact detected in firmware output." >&2
    exit 1
fi

# Preserve the complete package feed output as a separate installable APK archive.
PACKAGE_DIR="$BASE_PATH/../$BUILD_DIR/bin/packages"
if [[ ! -d "$PACKAGE_DIR" ]] || ! find "$PACKAGE_DIR" -type f -name '*.apk' -print -quit | grep -q .; then
    echo "Error: package build output is missing; refusing to publish an incomplete firmware release." >&2
    exit 1
fi
PACKAGE_ARCHIVE="immortalwrt-qualcommax-ipq60xx-$BUILD_DATE-packages.tar.gz"
tar -czf "$FIRMWARE_DIR/$PACKAGE_ARCHIVE" -C "$BASE_PATH/../$BUILD_DIR/bin" packages
test -s "$FIRMWARE_DIR/$PACKAGE_ARCHIVE"

echo "Wi-Fi-enabled $Build_Variant firmware copied to: $FIRMWARE_DIR"
