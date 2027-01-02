#!/usr/bin/env bash
set -e

update_golang() {
    if [[ -d "$BUILD_DIR/feeds/packages/lang/golang" ]]; then
        rm -rf "$BUILD_DIR/feeds/packages/lang/golang"
        if ! git clone --depth 1 -b "$GOLANG_BRANCH" "$GOLANG_REPO" "$BUILD_DIR/feeds/packages/lang/golang"; then
            echo "错误：克隆 golang 仓库 $GOLANG_REPO 失败" >&2
            exit 1
        fi
        echo "✓ golang 软件包更新完成"
    fi
}

 
# ImmortalWrt's packages feed no longer carries the Rust toolchain helper
# required by QuickFile. Replace only feeds/packages/lang/rust with the
# maintained compatible Rust feed before feeds index/install.
update_rust() {
    local rust_dir="$BUILD_DIR/feeds/packages/lang/rust"
    rm -rf "$rust_dir"
    if ! git clone --depth 1 -b "$RUST_BRANCH" "$RUST_REPO" "$rust_dir"; then
        echo "错误：克隆 Rust 仓库 $RUST_REPO 分支 $RUST_BRANCH 失败" >&2
        exit 1
    fi
    for required in Makefile rust-package.mk rust-host-build.mk rust-values.mk; do
        if [[ ! -s "$rust_dir/$required" ]]; then
            echo "错误：Rust feed 缺少必要文件 $required" >&2
            exit 1
        fi
    done
    echo "✓ Rust feed 更新完成，QuickFile 所需 rust-package.mk 已就位"
}

remove_attendedsysupgrade() {
    find "$BUILD_DIR/feeds/luci/collections" -name "Makefile" -print0 |
    while IFS= read -r -d '' makefile; do
        if grep -q "luci-app-attendedsysupgrade" "$makefile"; then
            sed -i '/luci-app-attendedsysupgrade/d' "$makefile"
        fi
    done
}


# Concord is pinned to an upstream musl AArch64 release asset and packaged locally.
# The LuCI application is maintained in this repository; no Mihomo/OpenClash
# package or runtime assumptions are carried into the Concord integration.
stage_concord() {
    local source_dir="$BASE_PATH/package"
    local target_root="$BUILD_DIR/package"
    local luci_feed_dir="$BUILD_DIR/feeds/luci/applications/luci-app-concord"
    if [[ ! -s "$source_dir/concord/Makefile" || ! -s "$source_dir/luci-app-concord/Makefile" ]]; then
        echo "错误：缺少本地 Concord 软件包定义" >&2
        exit 1
    fi

    # The core is a normal OpenWrt package. LuCI applications must be installed
    # through the luci feed so feeds metadata exposes their Kconfig symbol.
    rm -rf "$target_root/concord" "$luci_feed_dir"
    mkdir -p "$target_root" "$(dirname "$luci_feed_dir")"
    cp -a "$source_dir/concord" "$target_root/concord"
    cp -a "$source_dir/luci-app-concord" "$luci_feed_dir"
    grep -q 'PKG_VERSION:=0.1.1' "$target_root/concord/Makefile"
    grep -q '05bb3193f2be25218bdc68857bb457c1333444fcf826c213e30964d8f2698a12' "$target_root/concord/Makefile"
    echo "✓ Concord core and luci-app-concord staged (pinned v0.1.1+3 AArch64 musl)"
}

clone_diskman() {
    local temp_dir="$BUILD_DIR/.tmp-diskman"
    local target_dir="$BUILD_DIR/package/luci-app-diskman"
    rm -rf "$temp_dir" "$target_dir"
    git clone --depth 1 -b master https://github.com/lisaac/luci-app-diskman.git "$temp_dir"
    test -s "$temp_dir/applications/luci-app-diskman/Makefile"
    mkdir -p "$(dirname "$target_dir")"
    mv "$temp_dir/applications/luci-app-diskman" "$target_dir"
    rm -rf "$temp_dir"
    echo "✓ Diskman package staged from lisaac/luci-app-diskman"
}
