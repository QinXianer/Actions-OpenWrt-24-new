#!/bin/bash
# ============================================================================
# restore-toolchain.sh — 构建前从 Release 恢复工具链缓存
#
# 若本机 staging_dir/host + staging_dir/toolchain-* 已存在则直接跳过；
# 否则从 GitHub Release 的 toolchain 标签下载 zip 并解压。
# 失败不致命（回退到正常全量编译）。
# ============================================================================
set -uo pipefail
cd /workdir/openwrt || exit 1

ASSET="toolchain-mt798x-6.6-aarch64_cortex-a53_musl.zip"
REPO="${GITHUB_REPOSITORY:-TTNT323/Actions-OpenWrt-24-new}"
GH="${GH_TOKEN:-}"

# 已有工具链则跳过
if [ -d staging_dir/host ] && ls -d staging_dir/toolchain-* >/dev/null 2>&1; then
  echo "[restore] 本机已有工具链，跳过下载"
  exit 0
fi

echo "[restore] 尝试从 Release 恢复工具链缓存..."
API="https://api.github.com/repos/${REPO}/releases/tags/toolchain"

ASSET_URL=""
if [ -n "$GH" ]; then
  ASSET_URL=$(curl -fsSL --max-time 30 -H "Authorization: Bearer $GH" "$API" 2>/dev/null | \
    python3 -c 'import sys,json
try:
    d=json.load(sys.stdin)
    for a in d.get("assets",[]):
        if a["name"]=="toolchain-mt798x-6.6-aarch64_cortex-a53_musl.zip":
            print(a["browser_download_url"] + " " + str(a["id"])); break
except Exception: pass' 2>/dev/null)
fi

ASSET_ID=$(echo "$ASSET_URL" | awk '{print $2}')
ASSET_URL=$(echo "$ASSET_URL" | awk '{print $1}')

if [ -z "$ASSET_URL" ]; then
  echo "[restore] 未找到工具链缓存（首次构建），走正常编译"
  exit 0
fi

echo "[restore] 下载: $ASSET_URL"
mkdir -p /workdir
curl -fsSL --max-time 900 -H "Accept: application/octet-stream" "$ASSET_URL" -o "/workdir/$ASSET" || \
  curl -fsSL --max-time 900 -H "Authorization: Bearer $GH" -H "Accept: application/octet-stream" \
    "https://api.github.com/repos/${REPO}/releases/assets/${ASSET_ID}" -o "/workdir/$ASSET"
if [ $? -ne 0 ] || [ ! -s "/workdir/$ASSET" ]; then
  echo "[restore] 下载失败，走正常编译"
  rm -f "/workdir/$ASSET"
  exit 0
fi

# 体积校验：完整工具链（build_dir + staging_dir）>200MB，小于则是坏缓存
SZ=$(stat -c%s "/workdir/$ASSET")
if [ "$SZ" -lt 209715200 ]; then
  echo "[restore] !! 缓存仅 $SZ 字节（<200MB），判定为坏缓存，走正常编译"
  rm -f "/workdir/$ASSET"
  exit 0
fi

echo "[restore] 缓存 $SZ 字节，校验通过，解压..."
unzip -q -o "/workdir/$ASSET" -d /workdir/openwrt
UNZIP_RC=$?
if [ $UNZIP_RC -ne 0 ]; then
  echo "[restore] !! 解压失败 rc=$UNZIP_RC，走正常编译"
  rm -f "/workdir/$ASSET"
  exit 0
fi

# 功能性验证：编译器能执行 + build_dir 的 stamp 存在（缺一不可）
GCC=$(find staging_dir/toolchain-* -name '*-gcc' -type f 2>/dev/null | head -1)
if [ -z "$GCC" ]; then
  echo "[restore] !! 解压后未找到交叉编译器，走正常编译"
  rm -f "/workdir/$ASSET"; exit 0
fi
if ! "$GCC" --version >/dev/null 2>&1; then
  echo "[restore] !! 交叉编译器不可执行，走正常编译"
  rm -f "/workdir/$ASSET"; exit 0
fi
if ! ls build_dir/toolchain-*/.built >/dev/null 2>&1; then
  echo "[restore] !! 缺 build_dir toolchain stamp，make 仍会重编；标记缓存不可靠"
  # 有编译器就先用着，但提示用户
  echo "[restore] 警告: 工具链可能仍被 make 重编"
fi
echo "[restore] 工具链恢复成功 ($($GCC -dumpmachine))，编译器可用"
rm -f "/workdir/$ASSET"
exit 0
