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
# 对内核 syncconfig 卡死毫无作用。MITIGATION_TSA/VMSCAPE 卡死的真正修复已移到
# diy-part2.sh：按 upstream openwrt PR #19354 的官方修法，向 target/linux/x86/
# config-6.6 补 CONFIG_MITIGATION_TSA=y 和 CONFIG_MITIGATION_VMSCAPE=y。

# ---------------------------------------------------------------- 主循环
for round in $(seq 1 "$MAX_ROUNDS"); do
  echo "============================================================"
  echo " 编译轮次 $round / $MAX_ROUNDS  (增量编译，不清理 build_dir)"
  echo "============================================================"

  pub_state "compiling" "$round" 0

  rm -f /tmp/build-$round.log /tmp/build-$round.err
  make -j$(nproc) V=s 2>&1 | tee /tmp/build-$round.log
  rc=${PIPESTATUS[0]}

  # ---- 并行竞态自动恢复：-jN 失败后用 -j1 增量重试 ----
  if [ "$rc" -ne 0 ]; then
    echo "::warning::并行编译失败 rc=$rc，轮次 $round，自动 -j1 增量重试..."
    make -j1 V=s 2>&1 | tee -a /tmp/build-$round.log
    rc=${PIPESTATUS[0]}
    if [ "$rc" -eq 0 ]; then
      echo "::notice::-j1 增量重试成功，轮次 $round"
      pub_state "success" "$round" 0
      echo "$round" > /tmp/ci_round
      exit 0
    fi
  fi

  if [ "$rc" -eq 0 ]; then
    echo "::notice::编译成功，轮次 $round"
    pub_state "success" "$round" 0
    echo "$round" > /tmp/ci_round
    exit 0
  fi

  echo "::warning::编译失败 rc=$rc（-j1 重试仍失败），轮次 $round，等待修复..."

  # ---- 收集错误 ----
  {
    echo "# Round $round  make exit=$rc  $(date -u)"
    echo
    echo "## 错误行"
    grep -nE "error:|Error [0-9]+|No rule to make target|undefined reference|fatal error|cannot find|not found" \
      /tmp/build-$round.log 2>/dev/null | head -150
    echo
    echo "## Makefile 相关"
    grep -nE "make\[[0-9]+\]: \*\*\*" /tmp/build-$round.log 2>/dev/null | head -80
    echo
    echo "## 最后 60 行"
    tail -60 /tmp/build-$round.log 2>/dev/null
  } > "$STATE/errors.txt"

  # ---- 失败包单核 V=s 重编 ----
  FAILED_PKGS=$(grep -oE "[a-zA-Z0-9_./+-]+ failed to build" /tmp/build-$round.log 2>/dev/null \
    | sed 's/ failed to build$//' | sort -u)
  {
    echo "## 失败包单核 V=s 重编  round $round"
    for p in $FAILED_PKGS; do
      echo "===== $p/compile ====="
      make -j1 V=s "$p/compile" 2>&1 | tail -250
      echo "===== end $p ====="
    done
  } > "$STATE/failed_pkg_detail.txt"

  # ---- 等待 FIX.sh ----
  rm -f "$STATE/FIX.sh"
  pub_state "waiting_fix" "$round" "$rc"

  waited=0
  while [ "$waited" -lt "$WAIT_SEC" ]; do
    git -C "$CHAN_DIR" fetch -q origin "$DEBUG_BRANCH" 2>/dev/null || true
    git -C "$CHAN_DIR" reset -q --hard "origin/$DEBUG_BRANCH" 2>/dev/null || true
    if [ -s "$STATE/FIX.sh" ]; then
      echo "[ci-loop] 收到 FIX.sh ($(wc -c < "$STATE/FIX.sh") bytes)"
      break
    fi
    sleep "$POLL_SEC"
    waited=$((waited + POLL_SEC))
  done

  if [ ! -s "$STATE/FIX.sh" ]; then
    echo "::error::等待修复超时 (${WAIT_SEC}s)"
    pub_state "timeout" "$round" "$rc"
    exit 1
  fi

  # ---- 应用修复 ----
  cp "$STATE/FIX.sh" /tmp/FIX.sh
  chmod +x /tmp/FIX.sh
  bash /tmp/FIX.sh 2>&1 | tee -a /tmp/build-$round.log
  fixrc=${PIPESTATUS[0]}
  if [ "$fixrc" -ne 0 ]; then
    echo "::error::FIX.sh 执行失败 rc=$fixrc"
    pub_state "fix_failed" "$round" "$fixrc"
    exit 1
  fi
  rm -f "$STATE/FIX.sh"
  pub_state "fixed" "$round" "$rc"
done

echo "::error::达到最大轮次 $MAX_ROUNDS，仍未编译成功"
exit 1
