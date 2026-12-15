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

remove_attendedsysupgrade() {
    find "$BUILD_DIR/feeds/luci/collections" -name "Makefile" -print0 |
    while IFS= read -r -d '' makefile; do
        if grep -q "luci-app-attendedsysupgrade" "$makefile"; then
            sed -i '/luci-app-attendedsysupgrade/d' "$makefile"
        fi
    done
}


# Third-party packages not present in the selected upstream feeds are staged
# under package/extra so they are indexed by the normal OpenWrt build system.
clone_openclash() {
    local temp_dir="$BUILD_DIR/.tmp-openclash"
    local target_dir="$BUILD_DIR/package/extra/luci-app-openclash"
    rm -rf "$temp_dir" "$target_dir"
    git clone --depth 1 -b master https://github.com/vernesong/OpenClash.git "$temp_dir"
    test -s "$temp_dir/luci-app-openclash/Makefile"
    mkdir -p "$(dirname "$target_dir")"
    mv "$temp_dir/luci-app-openclash" "$target_dir"
    rm -rf "$temp_dir"
    echo "✓ OpenClash package staged from vernesong/OpenClash"
}

clone_diskman() {
    local temp_dir="$BUILD_DIR/.tmp-diskman"
    local target_dir="$BUILD_DIR/package/extra/luci-app-diskman"
    rm -rf "$temp_dir" "$target_dir"
    git clone --depth 1 -b master https://github.com/lisaac/luci-app-diskman.git "$temp_dir"
    test -s "$temp_dir/applications/luci-app-diskman/Makefile"
    mkdir -p "$(dirname "$target_dir")"
    mv "$temp_dir/applications/luci-app-diskman" "$target_dir"
    rm -rf "$temp_dir"
    echo "✓ Diskman package staged from lisaac/luci-app-diskman"
}
