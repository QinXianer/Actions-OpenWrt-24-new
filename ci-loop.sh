#!/bin/bash
# ============================================================================
# ci-loop.sh - 编译-失败-等待修复-原地续编 循环
# 修改版：加 V=s 输出详细错误，缩短等待时间
# ============================================================================
set -u

DEBUG_BRANCH="${DEBUG_BRANCH:-ci-debug}"
MAX_ROUNDS="${MAX_ROUNDS:-6}"
WAIT_SEC="${WAIT_SEC:-60}"      # 缩短到 60 秒
POLL_SEC="${POLL_SEC:-10}"

SRC_DIR="/workdir/openwrt"
CHAN_DIR="/tmp/cichan"
STATE="$CHAN_DIR/ci-state"

cd "$SRC_DIR" || exit 1

git config user.name  "github-actions[bot]"
git config user.email "github-actions[bot]@users.noreply.github.com"

# ---------------------------------------------------------------- 通道初始化
init_channel() {
  rm -rf "$CHAN_DIR"
  CHAN_URL="https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git"
  if git clone --depth 1 --branch "$DEBUG_BRANCH" "$CHAN_URL" "$CHAN_DIR" 2>/tmp/chan-clone.err; then
    echo "[ci-loop] 已连接调试通道分支 $DEBUG_BRANCH"
  else
    echo "[ci-loop] clone 失败，使用本地 init (原因: $(head -1 /tmp/chan-clone.err))"
    mkdir -p "$CHAN_DIR"
    cd "$CHAN_DIR"
    git init -q
    git remote add origin "$CHAN_URL"
    git checkout -qb "$DEBUG_BRANCH"
    echo "# ci channel" > README.md
    git add README.md
    git -c user.name="github-actions[bot]" \
        -c user.email="github-actions[bot]@users.noreply.github.com" \
        commit -q -m "ci: init channel"
    git push -q -u origin "$DEBUG_BRANCH" 2>/tmp/chan-push.err || {
      echo "[ci-loop] !! 通道 push 失败: $(head -1 /tmp/chan-push.err)"
    }
    echo "[ci-loop] 新建调试通道分支 $DEBUG_BRANCH"
    cd "$SRC_DIR"
  fi
  mkdir -p "$STATE"
}

pub_state() {
  local phase="$1" round="$2" rc="$3" ts
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  cat > "$STATE/status.json" <<EOF
{"phase":"$phase","round":$round,"exit":$rc,"ts":"$ts","repo":"$GITHUB_REPOSITORY","run":"$GITHUB_RUN_ID"}
EOF
  cd "$CHAN_DIR"
  git add -A
  if ! git diff --cached --quiet; then
    git -c user.name="github-actions[bot]" \
        -c user.email="github-actions[bot]@users.noreply.github.com" \
        commit -q -m "ci: $phase round=$round rc=$rc" 2>/dev/null || true
  fi
  if ! git push -q origin "$DEBUG_BRANCH" 2>/tmp/chan-push2.err; then
    echo "[ci-loop] !! status push 失败 (phase=$phase): $(head -1 /tmp/chan-push2.err)"
  fi
  cd "$SRC_DIR"
}

init_channel

# ---------------------------------------------------------------- 内核配置说明
# （2026-12-01 移除）此处原有一段 make olddefconfig，但顶层 toplevel.mk 根本没有
# olddefconfig 目标（只有 defconfig/oldconfig/menuconfig），跑了只会报 Error 1，
# 对内核 syncconfig 卡死毫无作用。MITIGATION_TSA 卡死的真正修复已移到 diy-part2.sh：
# 按 upstream openwrt PR #19354 的官方修法，向 target/linux/x86/config-6.6
# 补 CONFIG_MITIGATION_TSA=y。

# ---------------------------------------------------------------- 主循环
for round in $(seq 1 "$MAX_ROUNDS"); do
  echo "============================================================"
  echo " 编译轮次 $round / $MAX_ROUNDS  (增量编译，不清理 build_dir)"
  echo "============================================================"

  pub_state "compiling" "$round" 0

  rm -f /tmp/build-$round.log /tmp/build-$round.err
  make -j$(nproc) V=s 2>&1 | tee /tmp/build-$round.log
