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

# [关键修复] MITIGATION_TSA 是内核 6.6.97 引入的 x86 新配置符号。
# fork (ATTNT/immortalwrt-mt798x-6.6) 升级到 6.6.133 时，漏掉了上游
# openwrt PR #19354 (commit 05d8b93) 的配套配置修改，导致 x86 编译在
# syncconfig 阶段被交互式提示卡死（CI 非交互环境直接 Error 1）：
#   "Mitigate Transient Scheduler Attacks (MITIGATION_TSA) [Y/n/?] (NEW)"
# 官方修法 = 在 target/linux/x86/config-6.6 中补 CONFIG_MITIGATION_TSA=y
# 注意：顶层 make 没有 olddefconfig 目标（toplevel.mk 只有 defconfig/oldconfig），
# 跑 make olddefconfig 只会报 Error 1，起不到任何补全作用。
echo "[1] 补 CONFIG_MITIGATION_TSA=y 到 target/linux/x86/config-6.6..."
if grep -q '^CONFIG_MITIGATION_TSA' target/linux/x86/config-6.6; then
  echo "[1] 已存在，跳过"
else
  if grep -q '^CONFIG_MITIGATION_ITS=y' target/linux/x86/config-6.6; then
    sed -i '/^CONFIG_MITIGATION_ITS=y/a CONFIG_MITIGATION_TSA=y' target/linux/x86/config-6.6
  else
    echo 'CONFIG_MITIGATION_TSA=y' >> target/linux/x86/config-6.6
  fi
  echo "[1] 已添加 CONFIG_MITIGATION_TSA=y"
fi
grep -n 'MITIGATION' target/linux/x86/config-6.6 || true

# make defconfig 补全所有默认包和内核配置
echo "[2] 运行 make defconfig 补全配置..."
make defconfig 2>&1 | tail -5
echo "[2] defconfig 完成"

echo "=============================================================="
echo " DIY part 2 完成"
echo "=============================================================="
