#!/bin/bash
# 修复 x86 编译 syncconfig 交互提示卡死（两个缺口符号）
# 缺口已用上游 openwrt-24.10 (6.6.159) 碎片做全量差集验证：有且仅有以下两个：
# 1) MITIGATION_TSA     —— 内核 6.6.97 引入，上游 PR #19354 (commit 05d8b93) 官方修法
# 2) MITIGATION_VMSCAPE  —— 其后版本引入，上游 x86 碎片同样有此行
# 注意：每次 make 都会从碎片重新生成内核 .config（kernel-build.mk 的 STAMP_CONFIGURED
# 带 FORCE），所以必须补碎片文件本身；往已生成的 .config 追加会被覆盖、无意义。
# 幂等设计：diy-part2.sh 已预补过则全部跳过，本脚本退化为无害空转。
set -e
cd /workdir/openwrt

FRAG="target/linux/x86/config-6.6"
grep -q '^CONFIG_MITIGATION_TSA=y' "$FRAG" \
  || sed -i '/^CONFIG_MITIGATION_ITS=y/a CONFIG_MITIGATION_TSA=y' "$FRAG"
grep -q '^CONFIG_MITIGATION_VMSCAPE=y' "$FRAG" \
  || sed -i '/^CONFIG_MITIGATION_TSA=y/a CONFIG_MITIGATION_VMSCAPE=y' "$FRAG"
grep -n 'CONFIG_MITIGATION' "$FRAG" || true

echo "[FIX] 完成：x86 碎片已确保含 TSA + VMSCAPE，等待增量续编（build_dir 不清理）"
exit 0
