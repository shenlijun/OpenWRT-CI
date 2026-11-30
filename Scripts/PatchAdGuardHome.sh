#!/bin/sh
set -eu

script_dir="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)"
patch_file="$script_dir/../Patches/luci-app-adguardhome-web-button.patch"
feed=feeds/luci

if [ ! -r "$patch_file" ]; then
    echo "找不到补丁：$patch_file" >&2
    exit 1
fi

if [ ! -d "$feed/applications/luci-app-adguardhome" ]; then
    echo "找不到 $feed/applications/luci-app-adguardhome，请从已更新 feeds 的固件源码根目录运行。" >&2
    exit 1
fi

if git -C "$feed" apply --reverse --check "$patch_file" 2>/dev/null; then
    echo 'AdGuard Home 按钮补丁已应用'
    exit 0
fi

git -C "$feed" apply --check "$patch_file"
git -C "$feed" apply "$patch_file"
echo '已应用 AdGuard Home 按钮补丁'
