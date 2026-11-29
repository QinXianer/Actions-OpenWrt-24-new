#!/bin/bash
# ============================================================================
# pack-toolchain.sh — 打包 OpenWrt 交叉工具链，供后续构建复用
#
# 打包 staging_dir/host + staging_dir/toolchain-*。
# 注意：不能用 zip -y 保留符号链接，因为 host/bin 下的可执行文件几乎全是
# 指向 build_dir 的符号链接，-y 会把链接本身存进去（只有几百字节），
# 解压后不可用。必须解引用（-L 语义）把真实文件打进去。
# 用 tar + zstd/xz 更适合（能正确处理符号链接指向的目录结构）。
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
# 关键：不加 -y，让 zip 解引用符号链接，把真实可执行文件打进去。
# 之前用 -y 只存了链接（16KB 空壳），解压后不可用。
zip -r -q -1 "$OUT" "${DIRS[@]}"
rc=$?

if [ $rc -ne 0 ] || [ ! -s "$OUT" ]; then
  echo "[pack] 打包失败 rc=$rc"
  exit 1
fi

SZ=$(stat -c%s "$OUT")
echo "[pack] 工具链包: $OUT ($(du -h "$OUT" | cut -f1), $SZ bytes)"
# 体积校验：真正的工具链 zip 至少 100MB，小于则判定失败不上传
if [ "$SZ" -lt 104857600 ]; then
  echo "[pack] !! zip 仅 $SZ 字节（<100MB），疑似符号链接空壳，拒绝作为缓存"
  rm -f "$OUT"
  exit 1
fi

echo "$OUT" > /tmp/toolchain_zip_path
exit 0
