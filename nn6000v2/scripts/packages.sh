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
