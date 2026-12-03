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

# Add a feed source
#echo 'src-git helloworld https://github.com/fw876/helloworld' >>feeds.conf.default
#echo 'src-git passwall https://github.com/xiaorouji/openwrt-passwall' >>feeds.conf.default

# ===== 挂第三方源（标准 feed 格式） =====
echo 'src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages' >>feeds.conf.default
echo 'src-git passwall2 https://github.com/Openwrt-Passwall/openwrt-passwall2' >>feeds.conf.default
echo 'src-git argon https://github.com/jerrykuku/luci-theme-argon' >>feeds.conf.default
echo 'src-git mosdns https://github.com/sbwml/luci-app-mosdns' >>feeds.conf.default

# ===== 非标准 feed：sparse clone 进 package/ 目录 =====
# OpenClash：仓库 51GB 含大量 release 资产，只取 package/luci-app-openclash
git clone --depth 1 --filter=blob:none --sparse https://github.com/vernesong/OpenClash.git /tmp/openclash 2>/dev/null || true
if [ -d /tmp/openclash ]; then
  cd /tmp/openclash && git sparse-checkout set package/luci-app-openclash 2>/dev/null || true
  cp -r /tmp/openclash/package/luci-app-openclash package/ 2>/dev/null || true
  rm -rf /tmp/openclash
fi

# Quickstart + iStore 商店生态：kenzok8/openwrt-packages（含全部依赖闭包）
# 依赖链: luci-app-quickstart -> quickstart(预编译二进制, istoreos releases) + luci-app-store -> luci-lib-taskd -> taskd + luci-lib-xterm
git clone --depth 1 --filter=blob:none --sparse https://github.com/kenzok8/openwrt-packages.git /tmp/kenzo 2>/dev/null || true
if [ -d /tmp/kenzo ]; then
  cd /tmp/kenzo
  git sparse-checkout set luci-app-quickstart quickstart taskd luci-lib-taskd luci-lib-xterm luci-app-store 2>/dev/null || true
  cd -
  for pk in luci-app-quickstart quickstart taskd luci-lib-taskd luci-lib-xterm luci-app-store; do
    cp -r /tmp/kenzo/$pk package/ 2>/dev/null || true
  done
fi
