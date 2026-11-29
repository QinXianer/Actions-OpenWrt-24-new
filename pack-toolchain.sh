#!/bin/bash
# ============================================================================
# pack-toolchain.sh — 打包 OpenWrt 交叉工具链，供后续构建复用
#
# 关键：OpenWrt 判断工具链是否就绪，靠的是 build_dir/toolchain-* 里的
# stamp 文件；而 staging_dir 里的可执行文件多是指向 build_dir 的符号链接。
# 因此必须同时打包 build_dir 与 staging_dir，并解引用符号链接，
# 否则解压后 make 仍会重编工具链，或链接断裂导致编译器不可用。
# ============================================================================
set -uo pipefail
cd /workdir/openwrt || exit 1

OUT="/workdir/toolchain-mt798x-6.6-aarch64_cortex-a53_musl.zip"

DIRS=()
for d in \
  staging_dir/host \
  staging_dir/toolchain-* \
  build_dir/host \
  build_dir/toolchain-* ; do
  [ -e "$d" ] && DIRS+=("$d")
done

if [ ${#DIRS[@]} -eq 0 ]; then
  echo "[pack] 没有找到工具链目录，跳过打包"
  exit 0
fi

echo "[pack] 打包 ${#DIRS[@]} 个目录:"
printf '        %s\n' "${DIRS[@]}"

# 找交叉编译器用于验证
GCC=$(find staging_dir/toolchain-* -name '*-gcc' -type f 2>/dev/null | head -1)
[ -z "$GCC" ] && GCC=$(find build_dir/toolchain-* -name '*-gcc' -type f 2>/dev/null | head -1)
echo "[pack] 编译器样本: $GCC"
if [ -n "$GCC" ]; then
  "$GCC" --version >/dev/null 2>&1 || { echo "[pack] !! 编译器不可执行，放弃打包"; exit 1; }
fi

rm -f "$OUT"
# 不加 -y：解引用符号链接，把真实文件打进去（host/bin 几乎全是链接）
zip -r -q -1 "$OUT" "${DIRS[@]}"
rc=$?

if [ $rc -ne 0 ] || [ ! -s "$OUT" ]; then
  echo "[pack] 打包失败 rc=$rc"
  exit 1
fi

SZ=$(stat -c%s "$OUT")
echo "[pack] 工具链包: $OUT ($(du -h "$OUT" | cut -f1), $SZ bytes)"
# 完整工具链（build_dir + staging_dir）至少 200MB；小则判定为坏包
if [ "$SZ" -lt 209715200 ]; then
  echo "[pack] !! zip 仅 $SZ 字节（<200MB），疑似不完整，拒绝作为缓存"
  rm -f "$OUT"
  exit 1
fi

echo "$OUT" > /tmp/toolchain_zip_path
echo "[pack] 完成"
exit 0
