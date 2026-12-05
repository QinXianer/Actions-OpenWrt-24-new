#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part1.sh
# Description: OpenWrt DIY script part 1 (Before Update feeds)
#
# v5 (2026-12-05 最终版): mosdns 方案重构 —— 撤掉 sbwml main 分支 feed（过渡态，
#   luci 1.7.15 新语法 + mosdns 5.3.3 旧二进制错配的根源），改用 sbwml 官方 v5 分支
#   整仓 clone 到 package/（mosdns 5.3.4-r15 + luci-app-mosdns 1.7.15 + geo2txt 配套）。
#   v2ray-geodata 一并换 sbwml 版，golang 26.x 缓存到 /tmp（part2 在 feeds 装好后替换）。
#

# ===== 挂第三方源（标准 feed 格式）=====
# 注意：不再挂 sbwml mosdns feed（main 分支已删 mosdns 包且新旧错配），v5 走 package/ clone
echo 'src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages' >>feeds.conf.default
echo 'src-git passwall2 https://github.com/Openwrt-Passwall/openwrt-passwall2' >>feeds.conf.default
echo 'src-git argon https://github.com/jerrykuku/luci-theme-argon' >>feeds.conf.default

# ===== sbwml v5 全家桶：mosdns 5.3.4-r15 + luci-app-mosdns 1.7.15(配套) + geo2txt =====
# v5 分支为官方配套组合（带 stats_api 等 Go 补丁），与 luci 插件生成的配置语法一致
rm -rf package/mosdns
git clone --depth 1 -b v5 https://github.com/sbwml/luci-app-mosdns package/mosdns

# ===== v2ray-geodata 换 sbwml 版（v2ray-geoip + v2ray-geosite 单仓双包，配套 v5）=====
rm -rf package/v2ray-geodata
git clone --depth 1 https://github.com/sbwml/v2ray-geodata package/v2ray-geodata

# ===== golang 26.x 暂存（mosdns v5 需 go>=1.24.9，而 feeds 的 golang 是 1.23.x）=====
# feeds update 之前 feeds/packages 目录还不存在，此处先缓存到 /tmp，part2 再替换
rm -rf /tmp/golang26
git clone --depth 1 -b 26.x https://github.com/sbwml/packages_lang_golang /tmp/golang26

# ===== Quickstart + iStore 六件套（kenzok8/openwrt-packages）=====
# 2026-12-04 修复：上一版脚本 cd 进 /tmp/openclash 后 rm -rf 掉该目录，
# 随后 cd - 失败、cwd 停在 /tmp/kenzo，六个包被拷进不存在的路径，
# 又被 2>/dev/null || true 静默吞掉 —— 固件里最终没有 quickstart/iStore。
# 本版：全程绝对路径（git -C /cp 显式源与目标），不 cd、不吞错，末尾硬校验。
KENZO_PKGS="luci-app-quickstart quickstart taskd luci-lib-taskd luci-lib-xterm luci-app-store"
rm -rf /tmp/kenzo
git clone --depth 1 --filter=blob:none --sparse https://github.com/kenzok8/openwrt-packages.git /tmp/kenzo
git -C /tmp/kenzo sparse-checkout set $KENZO_PKGS
for pk in $KENZO_PKGS; do
  echo "copy $pk -> $PWD/package/"
  cp -r "/tmp/kenzo/$pk" "$PWD/package/"
done

# ===== 硬校验 1：六件套 =====
for pk in $KENZO_PKGS; do
  if [ ! -f "$PWD/package/$pk/Makefile" ]; then
    echo "::error::package/$pk/Makefile 缺失，quickstart/iStore 生态未就位"
    exit 1
  fi
done
echo "OK: quickstart/iStore 六件套已就位: $KENZO_PKGS"

# ===== 硬校验 2：sbwml v5 三组件（mosdns 二进制 / luci 插件 / geo2txt）=====
[ -f "package/mosdns/mosdns/Makefile" ]             || { echo "::error::sbwml v5 mosdns 包缺失"; exit 1; }
[ -f "package/mosdns/luci-app-mosdns/Makefile" ]    || { echo "::error::sbwml v5 luci-app-mosdns 缺失"; exit 1; }
[ -f "package/mosdns/geo2txt/Makefile" ]            || { echo "::error::sbwml v5 geo2txt 缺失"; exit 1; }
grep -q 'PKG_VERSION:=5.3.4' package/mosdns/mosdns/Makefile || { echo "::error::v5 分支版本异常（非 5.3.4）"; grep PKG_VERSION package/mosdns/mosdns/Makefile; exit 1; }
[ -f "package/v2ray-geodata/Makefile" ]             || { echo "::error::sbwml v2ray-geodata 缺失"; exit 1; }
[ -f "/tmp/golang26/golang/Makefile" ]              || { echo "::error::golang 26.x 缓存异常"; exit 1; }
echo "OK: mosdns v5 全家桶已就位（mosdns 5.3.4-r15 + luci 1.7.15 + geo2txt + geodata + golang26）"
