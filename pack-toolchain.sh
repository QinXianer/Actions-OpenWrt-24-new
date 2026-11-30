#!/bin/bash
# ============================================================================
# pack-toolchain.sh — 打包 OpenWrt 交叉工具链并分卷，供后续构建复用
#
# 为什么分卷：GitHub Release 单 asset 硬上限 2GiB。完整工具链 zip 约 4.9G，
# 即使 build_dir 瘦身后仍超限，故 split 成每卷 1800MiB 的 part 文件。
#
# 瘦身策略（保留）：清理 build_dir 编译中间产物，只留 stamp/控制文件，
# 把 zip 从 7.4G 降到 ~4.9G，减少分卷数与下载量。
# staging_dir 是运行时核心，完整保留。
# ============================================================================
set -uo pipefail
cd /workdir/openwrt || exit 1

OUT="/workdir/toolchain-mt798x-6.6-aarch64_cortex-a53_musl.zip"
PREFIX="/workdir/toolchain-part-"
LIMIT=$((2147483648))   # GitHub Release 2 GiB 硬上限
PART_SIZE="1800M"       # 每卷留 248MiB 余量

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

# 验证编译器（清理前，用 staging_dir 的成品）
GCC=$(find staging_dir/toolchain-* -name '*-gcc' -type f 2>/dev/null | head -1)
if [ -z "$GCC" ]; then
  echo "[pack] !! staging_dir 中未找到交叉编译器，放弃打包"
  exit 1
fi
if ! "$GCC" --version >/dev/null 2>&1; then
  echo "[pack] !! 编译器不可执行，放弃打包"
  exit 1
fi
echo "[pack] 编译器样本: $GCC"

# ===== 瘦身 build_dir：只保留 stamp/控制文件 =====
echo "[pack] 清理 build_dir 中间产物..."
BEFORE=$(du -sch build_dir/host build_dir/toolchain-* 2>/dev/null | tail -1 | cut -f1)
for bd in build_dir/host build_dir/toolchain-*; do
  [ -d "$bd" ] || continue
  find "$bd" -mindepth 1 -type f ! \( \
    -name '.*' -o -name 'stamp-*' -o -name '*.stamp' -o \
    -name 'Makefile' -o -name '*.mk' -o \
    -name 'Config*' -o -name '*.config' -o -name '*.in' \
  \) -delete 2>/dev/null || true
  find "$bd" -type d \( -name '.deps' -o -name '.libs' \) -exec rm -rf {} + 2>/dev/null || true
  find "$bd" -depth -type d -empty -delete 2>/dev/null || true
done
AFTER=$(du -sch build_dir/host build_dir/toolchain-* 2>/dev/null | tail -1 | cut -f1)
echo "[pack] build_dir 体积: $BEFORE -> $AFTER"

# ===== 诊断：打印 staging_dir 体积分布，便于后续优化 =====
echo "[pack] staging_dir 体积分布:"
du -sh staging_dir/host staging_dir/toolchain-* 2>/dev/null

# 目录可能被删空，重新收集
DIRS=()
for d in \
  staging_dir/host \
  staging_dir/toolchain-* \
  build_dir/host \
  build_dir/toolchain-* ; do
  [ -e "$d" ] && DIRS+=("$d")
done

# ===== 打包（默认 deflate）=====
# 关键：必须用 -y 保留符号链接。staging_dir/host/bin/gcc|g++ 是指向系统
# 编译器的符号链接；若不加 -y，zip 会解引用成固化 ELF 副本，在新 runner
# 上 gcc 驱动找不到 cc1 等配套组件，导致 prereq 的 working-gcc 检查失败。
rm -f "$OUT" "$PREFIX"*
zip -ry -q "$OUT" "${DIRS[@]}"
if [ $? -ne 0 ] || [ ! -s "$OUT" ]; then
  echo "[pack] !! 打包失败"
  exit 1
fi
SZ=$(stat -c%s "$OUT")
echo "[pack] 完整 zip: $OUT ($(du -h "$OUT" | cut -f1), $SZ bytes)"
if [ "$SZ" -lt 209715200 ]; then
  echo "[pack] !! zip 仅 $SZ 字节（<200MB），疑似不完整"
  rm -f "$OUT"; exit 1
fi

# ===== 分卷 =====
split -b "$PART_SIZE" "$OUT" "$PREFIX"
SPLIT_RC=$?
rm -f "$OUT"   # 删除完整包，节省 runner 磁盘
if [ $SPLIT_RC -ne 0 ]; then
  echo "[pack] !! split 失败 rc=$SPLIT_RC"
  rm -f "$PREFIX"*; exit 1
fi

PARTS=$(ls "$PREFIX"* 2>/dev/null | wc -l)
echo "[pack] 分卷完成，共 $PARTS 卷:"
ls -lh "$PREFIX"*

# 每卷必须 < 2GiB
for f in "$PREFIX"*; do
  s=$(stat -c%s "$f")
  if [ "$s" -ge "$LIMIT" ]; then
    echo "[pack] !! 分卷 $(basename "$f") $s 字节 >= 2GiB，异常"
    rm -f "$PREFIX"*; exit 1
  fi
done
# 分卷总大小应等于原 zip
TOTAL=$(du -cb "$PREFIX"* | tail -1 | cut -f1)
if [ "$TOTAL" -ne "$SZ" ]; then
  echo "[pack] !! 分卷总大小 $TOTAL != 原包 $SZ"
  rm -f "$PREFIX"*; exit 1
fi

echo "$PARTS" > /tmp/toolchain_part_count
echo "[pack] 完成，等待上传 $PARTS 个分卷"
exit 0
