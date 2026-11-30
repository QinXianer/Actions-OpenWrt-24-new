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

# CRC 完整性校验：分卷若混入旧包（新旧 aa/ab/ac 拼接）会产生畸形 zip，
# 仅靠大小判断无法识别。解压前先全量校验 CRC，坏包直接回退全量编译，
# 绝不把残缺工具链解压进 staging_dir 造成后续诡异编译错误。
echo "[restore] 校验 zip 完整性（CRC）..."
if ! unzip -tqq "/workdir/$ASSET" >/dev/null 2>&1; then
  echo "[restore] !! zip CRC 校验失败（分卷可能被新旧混拼），走正常编译"
  rm -f "/workdir/$ASSET" "$PREFIX"*; exit 0
fi
echo "[restore] 解压 $SZ 字节..."
unzip -q -o "/workdir/$ASSET" -d /workdir/openwrt
UNZIP_RC=$?
if [ $UNZIP_RC -ne 0 ]; then
  echo "[restore] !! 解压失败 rc=$UNZIP_RC，走正常编译"
  rm -f "/workdir/$ASSET" "$PREFIX"*; exit 0
fi

# ===== 修复 host 编译器符号链接（关键）=====
# pack-toolchain.sh 用 zip -r 打包时未加 -y，符号链接被解引用成普通文件副本。
# staging_dir/host/bin/gcc|g++ 原本是指向系统编译器的符号链接，解引用后
# 变成固化的 gcc ELF；解压到新 runner 后 gcc 驱动按自身路径找不到 cc1 等
# 配套组件，导致 prereq 的 working-gcc/working-g++ 检查失败：
#   "Please reinstall the GNU C Compiler (8 or later) - it appears to be broken"
# 这里删除固化副本，重建指向当前系统编译器的符号链接，让 prereq 通过。
echo "[restore] 重建 host 编译器符号链接..."
for t in gcc g++; do
  sysbin=$(command -v "$t" 2>/dev/null || true)
  if [ -n "$sysbin" ]; then
    rm -f "staging_dir/host/bin/$t"
    ln -sf "$sysbin" "staging_dir/host/bin/$t"
    echo "[restore]   $t -> $sysbin"
  fi
done
# 清掉旧的 prereq 标记，强制重新做依赖检查
rm -f staging_dir/host/.prereq-build
# 自检：host gcc 能编译一个最小 C 程序
if echo 'int main(void){return 0;}' | \
   staging_dir/host/bin/gcc -x c -o /tmp/.restore-gcc-test - >/dev/null 2>&1; then
  echo "[restore] host gcc 自检通过"
else
  echo "[restore] 警告: host gcc 自检未通过，prereq 将尝试自动重建链接"
fi
rm -f /tmp/.restore-gcc-test

# ===== 刷新 stamp 时间戳（关键：防止 make 全量重编工具链）=====
# workflow 每次都 rm -rf openwrt && git clone，源码文件 mtime 是「本次 clone 时间」；
# 而缓存包里的 stamp 是「上次打包时间」，必然比源码旧。OpenWrt 的 make 据此判定
# 工具链过期，于是把 tools/* 和 toolchain/* 全部重编一遍——既浪费 40+ 分钟，
# 又会让 binutils / conninfra 等在本就受限的 runner 上重编失败。
#
# 关键教训（v2）：只 touch stamp-*/*.stamp/.built 不够！include/host-build.mk 里
# host 工具的判定链是 .prepared<md5> -> .configured -> .built -> stamp/.<name>_installed，
# 漏掉 .prepared* /.configured / *.installed 任何一种，对应的 host 工具就会逐个重编
# （现象：make[3] -C tools/zstd|sed|tar|... compile 一个个打印）。toolchain 侧还有
# staging_dir/toolchain-*/info.mk / stamp/.ver_check 等。
# 因此这里把恢复出来的 build_dir + staging_dir 下【所有文件】mtime 统一刷到当前时刻
# （只改时间戳、不改内容），一次性覆盖所有 stamp 类型，让 make 认为工具链已是最新。
echo "[restore] 刷新 build_dir/staging_dir 全部时间戳，避免工具链全量重编..."
find build_dir staging_dir -type f -exec touch {} + 2>/dev/null || true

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
# ===== 缓存工具链场景：降级第三方包自带的 -Werror =====
# 用已编译好的缓存工具链（GCC 13.3 + musl 头文件）时，部分第三方包自带的
# -Werror 会和 musl 系统头文件冲突而编译失败；全新编译本机工具链时不触发。
# 因此补丁只放在这条「缓存命中恢复」路径上，源码仓保持原样，
# 全新构建（未命中缓存、上面已提前 exit 0）完全不受影响。
#   libusb   : -Werror=undef       撞 musl bits/alltypes.h 的 #if __AARCH64EB__
#   elfutils : -Werror=parentheses 撞 musl byteswap.h / endian.h 的宏
#   mii_mgr  : -Wall -Werror       撞 linux/sockios.h 的 SIOCGSTAMP 重定义
# echo "[restore] 缓存工具链场景：降级第三方包 -Werror..."
# if [ -f package/libs/libusb/Makefile ] && \
#    ! grep -q -- '-Wno-error=undef' package/libs/libusb/Makefile 2>/dev/null; then
#   sed -i 's/TARGET_CFLAGS += $(FPIC)/TARGET_CFLAGS += $(FPIC) -Wno-error=undef/' \
#     package/libs/libusb/Makefile 2>/dev/null || true
#   echo "[restore]   libusb: -Wno-error=undef"
# fi
# if [ -f package/libs/elfutils/Makefile ] && \
#    ! grep -q -- '-Wno-error=parentheses' package/libs/elfutils/Makefile 2>/dev/null; then
#   sed -i 's/-Wno-format-nonliteral/-Wno-format-nonliteral -Wno-error=parentheses/' \
#     package/libs/elfutils/Makefile 2>/dev/null || true
#   echo "[restore]   elfutils: -Wno-error=parentheses"
# fi
# if [ -f package/mtk/applications/mii_mgr/src/Makefile ]; then
#   sed -i 's/-Wall -Werror/-Wall -Wno-error/' \
#     package/mtk/applications/mii_mgr/src/Makefile 2>/dev/null || true
#   echo "[restore]   mii_mgr: -Wall -Wno-error"
# fi

echo "[restore] 工具链恢复成功 ($($GCC -dumpmachine))，编译器可用"
rm -f "/workdir/$ASSET" "$PREFIX"*
exit 0
