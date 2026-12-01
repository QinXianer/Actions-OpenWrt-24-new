#!/bin/bash
# 修复 MITIGATION_TSA 新内核配置项卡死 syncconfig 的问题
# 修法与上游 openwrt PR #19354 (commit 05d8b93) 完全一致：
#   在 target/linux/x86/config-6.6 中补 CONFIG_MITIGATION_TSA=y
# fork 升级到 6.6.133 时漏掉了这行，x86 编译在 syncconfig 阶段被交互提示卡死。
set -e
cd /workdir/openwrt

FRAG="target/linux/x86/config-6.6"
if ! grep -q '^CONFIG_MITIGATION_TSA' "$FRAG"; then
  if grep -q '^CONFIG_MITIGATION_ITS=y' "$FRAG"; then
    sed -i '/^CONFIG_MITIGATION_ITS=y/a CONFIG_MITIGATION_TSA=y' "$FRAG"
  else
    echo 'CONFIG_MITIGATION_TSA=y' >> "$FRAG"
  fi
  echo "[FIX] 已在 $FRAG 补 CONFIG_MITIGATION_TSA=y"
else
  echo "[FIX] $FRAG 已含 MITIGATION_TSA，跳过"
fi

# 已生成的内核 .config 同步补一行，让下一轮 syncconfig 不再问 (NEW)
shopt -s nullglob
for KCFG in build_dir/target-x86_64_musl/linux-*/linux-*/.config; do
  if ! grep -q '^CONFIG_MITIGATION_TSA' "$KCFG"; then
    echo 'CONFIG_MITIGATION_TSA=y' >> "$KCFG"
    echo "[FIX] 已在 $KCFG 追加 CONFIG_MITIGATION_TSA=y"
  fi
done

echo "[FIX] 完成：build_dir 未清理，工具链成果保留，等待增量续编"
exit 0
