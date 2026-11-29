#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part2.sh
# Description: OpenWrt DIY script part 2 (After Update feeds)
#
# Copyright (c) 2019-2024 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
set -e

echo "=============================================================="
echo " DIY part 2: EA0326GMP + MTK 闭源驱动 + 加速 + UPnP"
echo "=============================================================="

# ------------------------------------------------------------------
# 1. 无线日志级别降为 0（减少刷屏，登录可见）
# ------------------------------------------------------------------
WIFI_SH="package/mtk/applications/mtwifi-cfg/files/netifd/mtwifi.sh"
if [ -f "$WIFI_SH" ]; then
  sed -i '/wireless_add_vif "$name" "$ifname"/a iwpriv "$ifname" set Debug=0' "$WIFI_SH"
  echo "[1] mtwifi.sh 无线日志级别已设为 0"
else
  echo "[1] !! 警告: $WIFI_SH 不存在，跳过"
fi

# ------------------------------------------------------------------
# 2. 去掉 turboacc 强依赖的 luci-app-ttyd（本机不需要 ttyd）
# ------------------------------------------------------------------
TURBO_MK="package/mtk/applications/luci-app-turboacc-mtk/Makefile"
if [ -f "$TURBO_MK" ]; then
  sed -i 's/ +luci-app-ttyd//g' "$TURBO_MK"
  echo "[2] luci-app-turboacc-mtk 已移除 luci-app-ttyd 依赖"
else
  echo "[2] !! 警告: $TURBO_MK 不存在，跳过"
fi

# ------------------------------------------------------------------
# 3. 关键修复：EA0326GMP 从开源 mt76 驱动切换到 MTK 闭源驱动
#
#    原设备定义依赖:
#      kmod-mt7915e          <- 开源 mac80211/mt76 驱动
#      kmod-mt7981-firmware  <- mt76 用的固件
#      mt7981-wo-firmware    <- mt76 WED offload 固件
#    这三个会和 kmod-mt_wifi / kmod-conninfra / kmod-warp 抢同一块硬件，
#    同时打开会导致 mt_wifi 加载失败或无线完全不工作。
#
#    改为闭源驱动 + 对应的 Wi-Fi profile。
# ------------------------------------------------------------------
FIRMWARE_MK="target/linux/mediatek/image/filogic.mk"
if [ -f "$FIRMWARE_MK" ] && grep -q 'define Device/nokia_ea0326gmp' "$FIRMWARE_MK"; then
  # 3a. 替换 DEVICE_PACKAGES
  sed -i '/define Device\/nokia_ea0326gmp/,/^endef/{
    s|^  DEVICE_PACKAGES := .*|  DEVICE_PACKAGES := kmod-mt_wifi kmod-conninfra kmod-warp kmod-mediatek_hnat wifi-dats wifi-scripts mtwifi-cfg-ucode iwinfo-ucode luci-app-mtwifi-cfg|
  }' "$FIRMWARE_MK"

  # 3b. 只保留 sysupgrade.bin（避免生成 factory.bin 造成刷机混淆）
  sed -i '/define Device\/nokia_ea0326gmp/,/^endef/{
    /IMAGES += factory.bin/d
    /IMAGE\/factory.bin/d
  }' "$FIRMWARE_MK"

  echo "[3] EA0326GMP 设备定义已改为闭源驱动"
  sed -n '/define Device\/nokia_ea0326gmp/,/^endef/p' "$FIRMWARE_MK"
else
  echo "[3] !! 严重: 未找到 nokia_ea0326gmp 设备定义，闭源驱动未接入！"
  exit 1
fi

# ------------------------------------------------------------------
# 4. 校验闭源驱动相关包确实存在（防止 .config 里的选项被静默忽略）
# ------------------------------------------------------------------
echo "[4] 闭源驱动包存在性检查:"
MISS=0
for p in \
  "package/mtk/drivers/mt_wifi/Makefile" \
  "package/mtk/drivers/conninfra/Makefile" \
  "package/mtk/drivers/warp/Makefile" \
  "package/mtk/drivers/wifi-profile/Makefile" \
  "package/mtk/applications/mtkhqos_util/Makefile" \
  "package/mtk/applications/luci-app-eqos-mtk/Makefile" \
  "package/mtk/applications/luci-app-turboacc-mtk/Makefile" ; do
  if [ -f "$p" ]; then
    echo "    OK      $p"
  else
    echo "    MISSING $p"
    MISS=$((MISS+1))
  fi
done
[ "$MISS" -eq 0 ] || { echo "[4] !! 有 $MISS 个 MTK 包缺失"; exit 1; }

# ------------------------------------------------------------------
# 5. 硬件加速 / 硬件 QOS 的 config 兜底
#    （.config 已配好，这里再确保一次，避免编辑器丢行）
# ------------------------------------------------------------------
echo "[5] 写入加速与硬件 QOS 开关:"
ensure() { grep -q "^$1$" .config 2>/dev/null || echo "$1" >> .config; }

ensure "CONFIG_PACKAGE_kmod-mt_wifi=y"
ensure "CONFIG_PACKAGE_kmod-conninfra=y"
ensure "CONFIG_PACKAGE_kmod-warp=y"
ensure "CONFIG_PACKAGE_kmod-mediatek_hnat=y"
ensure "CONFIG_PACKAGE_wifi-dats=y"
# 使用原厂 25.12 的 ucode 组合（Lua 版 mtwifi-cfg / wifi-profile 会导致
# luci-app-mtwifi-cfg 依赖不满足，无线设置页面消失）
ensure "CONFIG_PACKAGE_wifi-scripts=y"
ensure "CONFIG_WIFI_SCRIPTS_UCODE=y"
ensure "CONFIG_PACKAGE_mtwifi-cfg-ucode=y"
ensure "CONFIG_PACKAGE_iwinfo-ucode=y"
ensure "CONFIG_PACKAGE_ucode-mod-iwinfo=y"
ensure "CONFIG_PACKAGE_ucode-mod-datconf=y"
ensure "CONFIG_PACKAGE_ucode-mod-l1parser=y"
ensure "CONFIG_PACKAGE_datconf=y"
ensure "CONFIG_MTK_MT_WIFI=m"
ensure "CONFIG_MTK_MT_WIFI_DRIVER_VERSION_7673=y"
ensure "CONFIG_MTK_MT_WIFI_MT7981_20260601=y"
ensure 'CONFIG_MTK_MT_WIFI_FIRMWARE_PATH_MT7981="mt7981-fw-20260601"'
ensure "CONFIG_MTK_WIFI_FW_BIN_LOAD=y"
ensure "CONFIG_MTK_WHNAT_SUPPORT=m"
ensure "CONFIG_MTK_WARP_V2=y"
ensure "CONFIG_MTK_FAST_NAT_SUPPORT=y"
ensure "CONFIG_MTK_QOS_R1_SUPPORT=y"
ensure "CONFIG_WED_HW_RRO_SUPPORT=y"
ensure "CONFIG_PACKAGE_mtkhqos_util=y"
ensure "CONFIG_PACKAGE_luci-app-eqos-mtk=y"
ensure "CONFIG_PACKAGE_luci-app-turboacc-mtk=y"
ensure "CONFIG_PACKAGE_luci-i18n-turboacc-mtk-zh-cn=y"
ensure "CONFIG_PACKAGE_luci-i18n-mtwifi-cfg-zh-cn=y"
ensure "CONFIG_TURBOACC_INCLUDE_NO_FASTPATH=y"
ensure "CONFIG_PACKAGE_kmod-ipt-fullconenat=y"
ensure "CONFIG_PACKAGE_kmod-nft-fullcone=y"
# 显式关闭 Lua 版（与 ucode 版冲突）
sed -i 's/^CONFIG_PACKAGE_mtwifi-cfg=y$/# CONFIG_PACKAGE_mtwifi-cfg is not set/' .config 2>/dev/null
sed -i 's/^CONFIG_PACKAGE_iwinfo=y$/# CONFIG_PACKAGE_iwinfo is not set/' .config 2>/dev/null
sed -i 's/^CONFIG_PACKAGE_wifi-profile=y$/# CONFIG_PACKAGE_wifi-profile is not set/' .config 2>/dev/null
echo "    done"

# ------------------------------------------------------------------
# 6. 关闭 mt76 系（避免与闭源驱动同时被选）
# ------------------------------------------------------------------
echo "[6] 关闭开源 mt76 驱动选项:"
for s in \
  "CONFIG_PACKAGE_kmod-mt7915e" \
  "CONFIG_PACKAGE_kmod-mt7981-firmware" \
  "CONFIG_PACKAGE_mt7981-wo-firmware" ; do
  if grep -q "^$s=y$" .config 2>/dev/null; then
    sed -i "s|^$s=y$|# $s is not set|" .config
    echo "    $s -> 已关闭"
  else
    echo "    $s 本就未启用"
  fi
done

echo "=============================================================="
echo " DIY part 2 完成"
echo "=============================================================="
