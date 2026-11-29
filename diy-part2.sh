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
echo " DIY part 2: EA0326GMP 无线日志 / turboacc 依赖 / 镜像精简"
echo "=============================================================="

# ------------------------------------------------------------------
# 1. 无线日志级别降为 0（减少刷屏，登录可见）
#
#    新驱动用 ucode 版 mtwifi-cfg-ucode，没有 Lua 版的
#    'wireless_add_vif ... iwpriv set Debug=0' 钩子。
#    ucode 版在 driver.uc 里提供了现成的 exec_iwpriv()，
#    且 apply_runtime_hooks() 在每个 AP 接口起来时被调用。
#    在 case "ap": 后插入一行，对该接口执行 Debug=0。
# ------------------------------------------------------------------
DRIVER_UC="package/mtk/applications/mtwifi-cfg-ucode/files/usr/share/ucode/mtwifi/driver.uc"
if [ -f "$DRIVER_UC" ]; then
  if grep -q 'exec_iwpriv(mtwifi_ifname, "Debug", "0")' "$DRIVER_UC"; then
    echo "[1] Debug=0 已存在，跳过"
  elif grep -q 'export function apply_runtime_hooks' "$DRIVER_UC" && grep -q 'case "ap":' "$DRIVER_UC"; then
    sed -i '/^[[:space:]]*case "ap":/a\			exec_iwpriv(mtwifi_ifname, "Debug", "0");' "$DRIVER_UC"
    echo "[1] driver.uc 已加入 iwpriv Debug=0（AP 接口建立时执行）"
  else
    echo "[1] !! 警告: driver.uc 锚点变化，跳过（请人工检查）"
  fi
else
  echo "[1] !! 警告: $DRIVER_UC 不存在，跳过"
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
# 3. 只保留 sysupgrade.bin（避免生成 factory.bin 造成刷机混淆）
# ------------------------------------------------------------------
FIRMWARE_MK="target/linux/mediatek/image/filogic.mk"
if [ -f "$FIRMWARE_MK" ] && grep -q 'define Device/nokia_ea0326gmp' "$FIRMWARE_MK"; then
  sed -i '/define Device\/nokia_ea0326gmp/,/^endef/{
    /IMAGES += factory.bin/d
    /IMAGE\/factory.bin/d
  }' "$FIRMWARE_MK"
  echo "[3] EA0326GMP 已禁用 factory.bin，只保留 sysupgrade.bin"
  sed -n '/define Device\/nokia_ea0326gmp/,/^endef/p' "$FIRMWARE_MK"
else
  echo "[3] !! 警告: 未找到 nokia_ea0326gmp 设备定义，跳过"
fi

echo "=============================================================="
echo " DIY part 2 完成"
echo "=============================================================="
