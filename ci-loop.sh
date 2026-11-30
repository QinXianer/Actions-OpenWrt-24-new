#!/bin/bash
# ============================================================================
# ci-loop.sh - 编译-失败-等待修复-原地续编 循环
#
# 设计目标：编译失败时不销毁 build_dir，不从头开始；
#           把错误写入 ci-debug 分支，等外部写入 FIX.sh，
#           应用后继续 make（增量编译），成功后把改动推回源码仓库。
# ============================================================================
set -u

DEBUG_BRANCH="${DEBUG_BRANCH:-ci-debug}"
MAX_ROUNDS="${MAX_ROUNDS:-6}"
WAIT_SEC="${WAIT_SEC:-14400}"     # 最多等 4 小时
POLL_SEC="${POLL_SEC:-20}"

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
    # 必须有一个初始提交，否则首次 push 会被拒绝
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

# ---------------------------------------------------------------- 主循环
for round in $(seq 1 "$MAX_ROUNDS"); do
  echo "============================================================"
  echo " 编译轮次 $round / $MAX_ROUNDS  (增量编译，不清理 build_dir)"
  echo "============================================================"

  pub_state "compiling" "$round" 0

  rm -f /tmp/build-$round.log /tmp/build-$round.err
  make -j$(nproc) 2>&1 | tee /tmp/build-$round.log
  rc=${PIPESTATUS[0]}

  # ---- 并行竞态自动恢复：OpenWrt 标准做法是 -jN 失败后用 -j1 增量重试 ----
  # 多个 target 包之间偶发隐式依赖竞态（-j4 时 A/B 包随机失败，且每次失败包不同），
  # 单核增量重编即可通过。build_dir 保留，重试很快，不必等外部 FIX.sh。
  if [ "$rc" -ne 0 ]; then
    echo "::warning::并行编译失败 rc=$rc，轮次 $round，自动 -j1 增量重试..."
    make -j1 2>&1 | tee -a /tmp/build-$round.log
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

  # ---- 收集错误：错误行 + 上下文 + 涉及文件 ----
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

  # ---- 对失败包做单核 V=s 重编，抓真实错误（治 -j 并行刷掉错误行的问题）----
  FAILED_PKGS=$(grep -oE "[a-zA-Z0-9_./+-]+ failed to build" /tmp/build-$round.log 2>/dev/null \
    | sed 's/ failed to build$//' | sort -u)
  {
    echo "## 失败包单核 V=s 重编（真实错误）  round $round"
    for p in $FAILED_PKGS; do
      echo "===== $p/compile ====="
      make -j1 V=s "$p/compile" 2>&1 | tail -250
      echo "===== end $p ====="
    done
  } > "$STATE/failed_pkg_detail.txt"

  # ---- 当前源码树差异（便于外部判断已改过什么）----
  (cd "$SRC_DIR" && git diff -- package target 2>/dev/null | head -2000) > "$STATE/current.diff"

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
    if [ $((waited % 300)) -eq 0 ]; then
      echo "[ci-loop] 已等待 ${waited}s ..."
    fi
  done

  if [ ! -s "$STATE/FIX.sh" ]; then
    echo "::error::等待修复超时 (${WAIT_SEC}s)"
    pub_state "timeout" "$round" "$rc"
    exit 1
  fi

  # ---- 应用修复（在 runner 原地，build_dir 保留）----
  cp "$STATE/FIX.sh" /tmp/FIX.sh
  chmod +x /tmp/FIX.sh
  bash /tmp/FIX.sh 2>&1 | tee -a /tmp/build-$round.log
  fixrc=${PIPESTATUS[0]}
  if [ "$fixrc" -ne 0 ]; then
    echo "::error::FIX.sh 执行失败 rc=$fixrc"
    pub_state "fix_failed" "$round" "$fixrc"
    exit 1
  fi

  # 标记修复已消费，避免重复应用
  rm -f "$STATE/FIX.sh"
  pub_state "fixed" "$round" "$rc"
done

echo "::error::达到最大轮次 $MAX_ROUNDS，仍未编译成功"
exit 1
