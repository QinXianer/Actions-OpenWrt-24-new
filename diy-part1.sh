#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part1.sh
# Description: OpenWrt DIY script part 1 (Before Update feeds)
#
# Copyright (c) 2019-2024 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#

# Uncomment a feed source
#sed -i 's/^#\(.*helloworld\)/\1/' feeds.conf.default

# ===== 挂第三方源（标准 feed 格式） =====
echo 'src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages' >>feeds.conf.default
echo 'src-git passwall2 https://github.com/Openwrt-Passwall/openwrt-passwall2' >>feeds.conf.default
echo 'src-git argon https://github.com/jerrykuku/luci-theme-argon' >>feeds.conf.default
echo 'src-git mosdns https://github.com/sbwml/luci-app-mosdns' >>feeds.conf.default

# ===== Quickstart + iStore 六件套（kenzok8/openwrt-packages） =====
# 2026-12-04 修复：上一版脚本 cd 进 /tmp/openclash 后 rm -rf 掉该目录，
# 随后 cd - 失败、cwd 停在 /tmp/kenzo，六个包被拷进不存在的路径，
# 又被 2>/dev/null || true 静默吞掉 —— 固件里最终没有 quickstart/iStore。
# 本版：全程绝对路径（git -C / cp 显式源与目标），不 cd、不吞错，末尾硬校验。
# 注：OpenClash 无需再 clone —— immortalwrt 自带 luci feed 已提供 luci-app-openclash。
KENZO_PKGS="luci-app-quickstart quickstart taskd luci-lib-taskd luci-lib-xterm luci-app-store"
rm -rf /tmp/kenzo
git clone --depth 1 --filter=blob:none --sparse https://github.com/kenzok8/openwrt-packages.git /tmp/kenzo
git -C /tmp/kenzo sparse-checkout set $KENZO_PKGS
for pk in $KENZO_PKGS; do
  echo "copy $pk -> $PWD/package/"
  cp -r "/tmp/kenzo/$pk" "$PWD/package/"
done

# ===== 硬校验：缺任何一个就让本步骤失败，绝不带着空包进 4.5 小时编译 =====
for pk in $KENZO_PKGS; do
  if [ ! -f "$PWD/package/$pk/Makefile" ]; then
    echo "::error::package/$pk/Makefile 缺失，quickstart/iStore 生态未就位"
    exit 1
  fi
done
echo "OK: quickstart/iStore 六件套已就位: $KENZO_PKGS"
