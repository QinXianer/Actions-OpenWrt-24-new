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

echo "=============================================================="
echo " DIY part 2: x86 AIO 配置补全"
echo "=============================================================="

cd openwrt

# 去掉 set -e，允许步骤失败不中断
# make defconfig 补全所有默认包和内核配置
echo "[1] 运行 make defconfig 补全配置..."
make defconfig 2>&1 | tail -5
echo "[1] defconfig 完成"

echo "=============================================================="
echo " DIY part 2 完成"
echo "=============================================================="
