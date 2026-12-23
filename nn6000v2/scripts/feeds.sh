#!/usr/bin/env bash

update_feeds() {
    local FEEDS_PATH="$BUILD_DIR/$FEEDS_CONF"
    if [[ -f "$BUILD_DIR/feeds.conf" ]]; then
        FEEDS_PATH="$BUILD_DIR/feeds.conf"
    fi

    sed -i '/^src-link/d' "$FEEDS_PATH"

    # The project explicitly uses the kenzok8 openwrt-packages feed for
    # approved third-party packages such as QuickFile. Keep it as a named
    # feed so package selection remains controlled by the device .config.
    if ! grep -Eq '^[[:space:]]*src-git[[:space:]]+openwrt_packages([[:space:]]|$)' "$FEEDS_PATH"; then
        printf '%s\n' 'src-git openwrt_packages https://github.com/kenzok8/openwrt-packages.git;master' >> "$FEEDS_PATH"
    fi
    # Enable openwrt_packages so approved LuCI applications and their dependencies
    # are available as buildable APKs. Package selection remains controlled by .config.
    # The video feed is desktop/graphics software and is not part of this router firmware.
    # Excluding it prevents Qt/Wayland Kconfig recursion and irrelevant host dependencies.
    sed -i -E '/^[[:space:]]*src-git[[:space:]]+video([[:space:]]|$)/d' "$FEEDS_PATH"
    rm -rf "$BUILD_DIR/feeds/video"

    if [ ! -f "$BUILD_DIR/include/bpf.mk" ]; then
        touch "$BUILD_DIR/include/bpf.mk"
    fi

    echo "=== 开始执行 feeds update ==="
    
    # 执行 feeds update
    (cd "$BUILD_DIR" && ./scripts/feeds clean && ./scripts/feeds update -a)
    
    echo "=== feeds update 完成 ==="
}

install_feeds() {
    cd "$BUILD_DIR" || exit 1
    
    echo "=== 开始安装 feeds 包 ==="
    
    # 先更新 feeds 索引
    echo "更新 feeds 索引..."
    ./scripts/feeds update -i
    
    
    # Install only the explicitly approved QuickFile packages from the
    # third-party feed. Keep the feed enabled, but do not link every unrelated
    # plugin into the build tree or expose unused Kconfig entries.
    ./scripts/feeds install -f -p openwrt_packages luci-app-quickfile quickfile

    # The third-party QuickFile Makefile still uses the pre-migration Rust
    # helper path (feeds/packages/lang/rust/rust-package.mk). Current
    # ImmortalWrt/OpenWrt exposes the same helper as include/rust-package.mk.
    # Rewrite only this stale include; keep the Rust host toolchain and
    # QuickFile package enabled in the standard firmware.
    local quickfile_makefile="$BUILD_DIR/feeds/openwrt_packages/luci-app-quickfile/quickfile/Makefile"
    if [[ ! -s "$quickfile_makefile" ]]; then
        echo "QuickFile package Makefile missing from openwrt_packages feed." >&2
        return 1
    fi
    if [[ ! -s "$BUILD_DIR/include/rust-package.mk" ]]; then
        echo "Current upstream Rust package helper is missing: include/rust-package.mk" >&2
        return 1
    fi
    if grep -Fq '$(TOPDIR)/feeds/packages/lang/rust/rust-package.mk' "$quickfile_makefile"; then
        sed -i 's@$(TOPDIR)/feeds/packages/lang/rust/rust-package.mk@$(INCLUDE_DIR)/rust-package.mk@' "$quickfile_makefile"
        echo "Updated QuickFile to use the current upstream Rust package helper."
    elif grep -Fq '$(INCLUDE_DIR)/rust-package.mk' "$quickfile_makefile"; then
        echo "QuickFile already uses the current upstream Rust package helper."
    else
        echo "Unrecognized QuickFile Rust helper include; refusing to patch blindly." >&2
        return 1
    fi

    # Install the official upstream feeds; the third-party feed is deliberately
    # limited to QuickFile so unrelated plugins are not pulled into this build.
    for dir in "$BUILD_DIR"/feeds/*; do
        if [ -d "$dir" ] && [[ ! "$dir" == *.tmp ]] && [[ ! "$dir" == *.index ]] && [[ ! "$dir" == *.targetindex ]]; then
            local feed_name=$(basename "$dir")
            if [[ "$feed_name" != "video" && "$feed_name" != "openwrt_packages" ]]; then
                ./scripts/feeds install -f -ap "$feed_name"
            fi
        fi
    done
    
    # These unused feed packages contain known self-referential Kconfig choices.
    # Remove their feed links so they cannot poison package metadata/defconfig.
    if [ -d "$BUILD_DIR/package/feeds" ]; then
        find "$BUILD_DIR/package/feeds" -mindepth 2 -maxdepth 2 \
            \( -name "fwknop" -o -name "luci-app-fwknopd" -o -name "squeezelite" \) \
            -exec rm -rf -- {} +
    fi
    echo "Removed unused fwknop and squeezelite packages with recursive Kconfig dependencies."

    echo "=== feeds 包安装完成 ==="
    cd - >/dev/null || exit 1
}