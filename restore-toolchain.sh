#!/bin/bash
# ============================================================================
# restore-toolchain.sh — 构建前从 Release 恢复工具链缓存（分卷版）
#
# 从 GitHub Release 的 toolchain 标签下载所有 toolchain-part-* 分卷，
# 按字典序合并还原 zip，解压并验证。失败不致命（回退全量编译）。
# 兼容瘦身后的 build_dir（只剩 stamp）。
# ============================================================================
set -uo pipefail
cd /workdir/openwrt || exit 1

ASSET="toolchain-mt798x-6.6-aarch64_cortex-a53_musl.zip"
PREFIX="/workdir/toolchain-part-"
REPO="${GITHUB_REPOSITORY:-TTNT323/Actions-OpenWrt-24-new}"
GH="${GH_TOKEN:-}"

# 已有工具链则跳过
if [ -d staging_dir/host ] && ls -d staging_dir/toolchain-* >/dev/null 2>&1; then
  echo "[restore] 本机已有工具链，跳过下载"
  exit 0
fi

echo "[restore] 尝试从 Release 恢复工具链缓存（分卷）..."
API="https://api.github.com/repos/${REPO}/releases/tags/toolchain"

# 列出所有分卷：name / browser_download_url / id
PARTS=$(curl -fsSL --max-time 30 -H "Authorization: Bearer $GH" "$API" 2>/dev/null | python3 -c '
import sys,json
try:
    d=json.load(sys.stdin)
    for a in d.get("assets",[]):
        n=a["name"]
        if n.startswith("toolchain-part-"):
            print(n, a["browser_download_url"], a["id"])
except Exception: pass
' 2>/dev/null)

if [ -z "$PARTS" ]; then
  echo "[restore] 未找到分卷缓存（首次构建），走正常编译"
  exit 0
fi
EXPECT=$(echo "$PARTS" | wc -l)
echo "[restore] 发现 $EXPECT 个分卷"

mkdir -p /workdir
rm -f "$PREFIX"* "/workdir/$ASSET"

# 下载每个分卷；任一失败则删掉该文件，外层靠数量校验兜底
echo "$PARTS" | while read name url id; do
  echo "[restore] 下载 $name"
  curl -fsSL --retry 3 --max-time 1800 -H "Accept: application/octet-stream" \
    "$url" -o "/workdir/$name" || \
  curl -fsSL --retry 3 --max-time 1800 -H "Authorization: Bearer $GH" \
    -H "Accept: application/octet-stream" \
    "https://api.github.com/repos/${REPO}/releases/assets/${id}" -o "/workdir/$name"
  if [ $? -ne 0 ] || [ ! -s "/workdir/$name" ]; then
    echo "[restore] !! $name 下载失败，移除"
    rm -f "/workdir/$name"
  fi
done

GOT=$(ls "$PREFIX"* 2>/dev/null | wc -l)
if [ "$GOT" -ne "$EXPECT" ]; then
  echo "[restore] 分卷不全 ($GOT/$EXPECT)，走正常编译"
  rm -f "$PREFIX"*; exit 0
fi

# 按字典序 aa/ab/ac 合并
echo "[restore] 合并 $GOT 个分卷..."
cat "$PREFIX"* > "/workdir/$ASSET"
SZ=$(stat -c%s "/workdir/$ASSET")
if [ "$SZ" -lt 209715200 ]; then
  echo "[restore] !! 合并后仅 $SZ 字节（<200MB），走正常编译"
  rm -f "/workdir/$ASSET" "$PREFIX"*; exit 0
fi

echo "[restore] 解压 $SZ 字节..."
unzip -q -o "/workdir/$ASSET" -d /workdir/openwrt
UNZIP_RC=$?
if [ $UNZIP_RC -ne 0 ]; then
  echo "[restore] !! 解压失败 rc=$UNZIP_RC，走正常编译"
  rm -f "/workdir/$ASSET" "$PREFIX"*; exit 0
fi

# 功能性验证
GCC=$(find staging_dir/toolchain-* -name '*-gcc' -type f 2>/dev/null | head -1)
if [ -z "$GCC" ] || ! "$GCC" --version >/dev/null 2>&1; then
  echo "[restore] !! 编译器不可用，走正常编译"
  rm -f "/workdir/$ASSET" "$PREFIX"*; exit 0
fi
STAMP=$(find build_dir/host build_dir/toolchain-* \
  \( -name '.built' -o -name 'stamp-*' -o -name '*.stamp' \) 2>/dev/null | head -1)
if [ -n "$STAMP" ]; then
  echo "[restore] stamp 已恢复: $STAMP"
else
  echo "[restore] 警告: 未找到 stamp，make 可能重编工具链"
fi
echo "[restore] 工具链恢复成功 ($($GCC -dumpmachine))，编译器可用"
rm -f "/workdir/$ASSET" "$PREFIX"*
exit 0
