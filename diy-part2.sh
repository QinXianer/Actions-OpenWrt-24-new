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

# [关键修复] 内核 6.6.97 引入 MITIGATION_TSA、其后版本引入 MITIGATION_VMSCAPE
# （均为 x86 专属符号）。fork (ATTNT/immortalwrt-mt798x-6.6) 升到 6.6.133 时
# 漏掉了上游 openwrt PR #19354 及后续的配套碎片修改，导致 x86 编译在
# syncconfig 阶段被交互提示依次卡死（第八次编译实证：第1轮死于 TSA，
# 补 TSA 后第2轮死于 VMSCAPE，errors.txt 均记录在 ci-debug 分支）。
# 已用上游 openwrt-24.10 (6.6.159) 碎片做全量差集校验：缺口有且仅有这两个符号，
# generic 碎片无实际缺口（TCP_AO 在 6.6.133 尚不存在，ARM64/MFD 符号在 x86 不可见）。
# 注意：顶层 make 没有 olddefconfig 目标（toplevel.mk 只有 defconfig/oldconfig），
# 跑 make olddefconfig 只会报 Error 1，起不到任何补全作用。
echo "[1] 补 target/linux/x86/config-6.6 缺失的 MITIGATION_TSA / VMSCAPE..."
FRAG="target/linux/x86/config-6.6"
grep -q '^CONFIG_MITIGATION_TSA=y' "$FRAG" \
  || sed -i '/^CONFIG_MITIGATION_ITS=y/a CONFIG_MITIGATION_TSA=y' "$FRAG"
grep -q '^CONFIG_MITIGATION_VMSCAPE=y' "$FRAG" \
  || sed -i '/^CONFIG_MITIGATION_TSA=y/a CONFIG_MITIGATION_VMSCAPE=y' "$FRAG"
grep -n 'CONFIG_MITIGATION' "$FRAG" || true

# make defconfig 补全所有默认包和内核配置
echo "[2] 运行 make defconfig 补全配置..."
make defconfig 2>&1 | tail -5
echo "[2] defconfig 完成"

echo "=============================================================="
echo " DIY part 2 完成"
echo "=============================================================="
