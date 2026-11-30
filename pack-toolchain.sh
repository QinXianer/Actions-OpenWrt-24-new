#!/bin/bash
# ============================================================================
# pack-toolchain.sh — 打包 OpenWrt 交叉工具链，供后续构建复用（瘦身版）
#
# 与旧版的区别：
#   - 打包前清理 build_dir/host 与 build_dir/toolchain-* 的编译中间产物，
#     只保留 stamp 与控制文件（它们是让 make 跳过重编的关键），
#     把 zip 从 7.4GB 压到 GitHub Release 2GB 上限以内。
#   - 用默认 deflate 压缩替代 -1（store），进一步减小体积。
#   - 上传前硬校验 2GiB，超限直接失败，避免再次收到 HTTP 422。
#
# 注意：staging_dir/ 是编译器运行依赖的成品，必须完整保留，不做清理。
# ============================================================================
set -uo pipefail
cd /workdir/openwrt || exit 1

OUT="/workdir/toolchain-mt798x-6.6-aarch64_cortex-a53_musl.zip"
LIMIT=$((2147483648))   # GitHub Release asset 2 GiB 硬上限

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

# 验证编译器（用 staging_dir 里的，清理不会影响它）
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

# ============================================================
# 瘦身：清理 build_dir 中间产物，只保留控制文件与 stamp
# 保留规则（满足任一即保留）：
#   所有隐藏文件（.built/.configured/.prepared/.installed/...）、
#   stamp-* 与 *.stamp、Makefile、*.mk、Config*、*.config、*.in
# 其余全部删除（.o/.a/.so/源码/可执行文件/autotools 中间物）
# ============================================================
echo "[pack] 清理 build_dir 中间产物..."
BEFORE=$(du -sch build_dir/host build_dir/toolchain-* 2>/dev/null | tail -1 | cut -f1)

for bd in build_dir/host build_dir/toolchain-*; do
  [ -d "$bd" ] || continue
  find "$bd" -mindepth 1 -type f ! \( \
    -name '.*' -o \
    -name 'stamp-*' -o -name '*.stamp' -o \
    -name 'Makefile' -o -name '*.mk' -o \
    -name 'Config*' -o -name '*.config' -o -name '*.in' \
  \) -delete 2>/dev/null || true
  # autotools 依赖目录，纯中间产物
  find "$bd" -type d \( -name '.deps' -o -name '.libs' \) -exec rm -rf {} + 2>/dev/null || true
  # 自底向上删空目录
  find "$bd" -depth -type d -empty -delete 2>/dev/null || true
done

AFTER=$(du -sch build_dir/host build_dir/toolchain-* 2>/dev/null | tail -1 | cut -f1)
echo "[pack] build_dir 体积: $BEFORE -> $AFTER"

# 目录可能被 find 删空，重新收集
DIRS=()
for d in \
  staging_dir/host \
  staging_dir/toolchain-* \
  build_dir/host \
  build_dir/toolchain-* ; do
  [ -e "$d" ] && DIRS+=("$d")
done

rm -f "$OUT"
zip -r -q "$OUT" "${DIRS[@]}"
rc=$?

if [ $rc -ne 0 ] || [ ! -s "$OUT" ]; then
  echo "[pack] 打包失败 rc=$rc"
  exit 1
fi

SZ=$(stat -c%s "$OUT")
echo "[pack] 工具链包: $OUT ($(du -h "$OUT" | cut -f1), $SZ bytes)"

if [ "$SZ" -lt 209715200 ]; then
  echo "[pack] !! zip 仅 $SZ 字节（<200MB），疑似不完整，拒绝作为缓存"
  rm -f "$OUT"
  exit 1
fi

if [ "$SZ" -ge "$LIMIT" ]; then
  echo "[pack] !! zip $SZ 字节 >= GitHub 2GiB 上限 ($LIMIT)"
  echo "[pack] !! 瘦身仍超限，请检查 staging_dir 体积或改用分卷上传"
  rm -f "$OUT"
  exit 1
fi

echo "$OUT" > /tmp/toolchain_zip_path
echo "[pack] 完成"
exit 0
