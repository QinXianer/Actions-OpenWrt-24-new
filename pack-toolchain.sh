#!/bin/bash
# ============================================================================
# pack-toolchain.sh — 打包 OpenWrt 交叉工具链，供后续构建复用
#
# 只打包 staging_dir/host 与 staging_dir/toolchain-*（工具链核心），
# 这些是 OpenWrt 判定"工具链已就绪、跳过重编"的依据。
# 输出 zip（保留符号链接 -y，快速压缩 -1）。
# ============================================================================
set -uo pipefail
cd /workdir/openwrt || exit 1

OUT="/workdir/toolchain-mt798x-6.6-aarch64_cortex-a53_musl.zip"

DIRS=()
for d in staging_dir/host staging_dir/toolchain-*; do
  [ -d "$d" ] && DIRS+=("$d")
done

if [ ${#DIRS[@]} -eq 0 ]; then
  echo "[pack] 没有找到工具链目录，跳过打包"
  exit 0
fi

echo "[pack] 打包 ${#DIRS[@]} 个目录:"
printf '        %s\n' "${DIRS[@]}"

rm -f "$OUT"
# -y 保留符号链接（关键，否则工具链符号链接损坏）
# -1 最快压缩（二进制已压缩，高压缩比收益很小）
zip -r -y -q -1 "$OUT" "${DIRS[@]}"
rc=$?

if [ $rc -ne 0 ] || [ ! -s "$OUT" ]; then
  echo "[pack] 打包失败 rc=$rc"
  exit 1
fi

echo "[pack] 工具链包: $OUT"
echo "[pack] 大小: $(du -h "$OUT" | cut -f1)"
echo "$OUT" > /tmp/toolchain_zip_path
exit 0
