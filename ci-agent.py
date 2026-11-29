#!/usr/bin/env python3
"""
ci-agent.py — 从本机自动接管 GitHub Actions 上失败的编译

工作流程：
 1. 读取 ci-debug 分支的 ci-state/status.json
 2. 若 phase=waiting_fix，读取 errors.txt + current.diff
 3. 调用 analyze() 生成 FIX.sh
 4. 把 FIX.sh 推回 ci-debug 分支
 5. runner 上的 ci-loop.sh 检测到 FIX.sh 后原地续编（增量 make）

用法：
  python ci-agent.py --repo TTNT323/Actions-OpenWrt-24-new --once
  python ci-agent.py --repo TTNT323/Actions-OpenWrt-24-new --watch 60
"""
import argparse, base64, json, os, re, sys, time
import urllib.request as u, urllib.error

PROXY = "http://127.0.0.1:7897"
op = u.build_opener(u.ProxyHandler({"http": PROXY, "https": PROXY}))

TOKFILE = r"D:\Harness\work\tok323.txt"
HDR = {"User-Agent": "ci-agent", "Accept": "application/vnd.github+json",
       "Content-Type": "application/json"}


def auth():
    HDR["Authorization"] = "Bearer " + open(TOKFILE, encoding="utf-8").read().strip()


def api(path, method="GET", data=None, retries=5):
    body = json.dumps(data).encode() if data is not None else None
    last = None
    for a in range(retries):
        try:
            req = u.Request("https://api.github.com" + path, data=body, headers=HDR, method=method)
            with op.open(req, timeout=180) as r:
                t = r.read().decode()
                return json.loads(t) if t else None
        except urllib.error.HTTPError as e:
            err = e.read().decode()[:300]
            last = "HTTP %d %s" % (e.code, err)
            if e.code in (403, 429) and a < retries - 1:
                time.sleep(5 * (a + 1)); continue
            raise RuntimeError(last)
        except Exception as e:
            last = repr(e)
            if a < retries - 1:
                time.sleep(3); continue
            raise RuntimeError(last)


def branch_sha(repo, br):
    """分支不存在时返回 None（构建尚未失败、runner 还没创建通道）"""
    try:
        d = api("/repos/%s/git/ref/heads/%s" % (repo, br))
        return d["object"]["sha"] if d else None
    except RuntimeError as e:
        if "404" in str(e):
            return None
        raise



def read_tree(repo, sha):
    d = api("/repos/%s/git/trees/%s?recursive=1" % (repo, sha))
    return {e["path"]: e for e in d["tree"] if e["type"] == "blob"}


def read_file(repo, sha):
    d = api("/repos/%s/git/blobs/%s" % (repo, sha))
    return base64.b64decode(d["content"]).decode("utf-8", "replace")


def put_file(repo, branch, path, content):
    """用 Git Data API 更新/创建分支上的单个文件，不依赖本地 clone"""
    br = branch_sha(repo, branch)
    if not br:
        raise RuntimeError("branch %s 不存在" % branch)
    commit = api("/repos/%s/git/commits/%s" % (repo, br))
    base = commit["tree"]["sha"]
    data = content.encode("utf-8")
    blob = api("/repos/%s/git/blobs" % repo, "POST",
               {"content": base64.b64encode(data).decode("ascii"), "encoding": "base64"})
    tree = api("/repos/%s/git/trees" % repo, "POST",
               {"base_tree": base,
                "tree": [{"path": path, "mode": "100644", "type": "blob", "sha": blob["sha"]}]})
    c = api("/repos/%s/git/commits" % repo, "POST",
            {"message": "ci-agent: %s" % path, "tree": tree["sha"], "parents": [br]})
    api("/repos/%s/git/refs/heads/%s" % (repo, branch), "PATCH", {"sha": c["sha"], "force": False})
    return c["sha"]


def analyze(errors, diff):
    """根据错误文本生成 runner 上可执行的修复脚本。"""
    lines = []
    lines.append("#!/bin/bash")
    lines.append("# ci-agent 自动生成，在 runner 上原地执行；build_dir 保留，后续 make 为增量")
    lines.append("set -e")
    lines.append("cd /workdir/openwrt")
    lines.append("")

    added = 0
    text = errors + "\n" + diff

    # 先剔除无害的 Kconfig 递归依赖提示（后面紧跟 "configuration written to .config"，
    # 说明 make defconfig 实际成功，不能当成致命错误去改 .config）
    lines_arr = errors.splitlines()
    fatal = []
    for idx, l in enumerate(lines_arr):
        if "recursive dependency detected" in l:
            continue
        if re.search(r"depends on \S+ depends on itself|symbol \S+ depends on \S+", l) and \
           any("recursive dependency" in x for x in lines_arr[max(0, idx - 3):idx]):
            continue
        fatal.append(l)
    errors = "\n".join(fatal)

    # 规则 1：缺包 -> feeds install
    miss_pkgs = [p for p in re.findall(
        r"Package/([A-Za-z0-9_.+\-]+) is missing", errors) if p]
    if miss_pkgs or "Unable to package index" in errors:
        lines.append("echo '[fix] 重新安装 feeds'")
        lines.append("./scripts/feeds update -a")
        lines.append("./scripts/feeds install -a")
        added += 1

    # 规则 2：CONFIG_ 符号无效 -> 关闭该符号
    # 只在"not found / unknown symbol / invalid / unmet"上下文里提取，
    # 避免误伤仅出现在编译命令行里的正常 CONFIG_ 符号。
    bad_syms = set()
    for l in errors.splitlines():
        if re.search(r"not found|unknown|invalid|unmet|no rule to make target", l, re.I):
            bad_syms.update(re.findall(r"(CONFIG_[A-Z][A-Z0-9_]+)", l))
    bad_syms = {s for s in bad_syms if len(s) > 8}
    for s in sorted(bad_syms):
        lines.append("sed -i 's/^%s=.*$/# %s is not set/' .config" % (s, s))
        added += 1

    # 规则 3：make 目标找不到 -> 常见路径修正
    if "No rule to make target" in errors:
        paths = re.findall(r"No rule to make target ['\"]([^'\"]+)['\"]", errors)
        for pth in paths:
            if "package/" in pth:
                pkg = pth.split("/")[1] if "/" in pth else ""
                lines.append("echo '[fix] No rule for %s' ; mkdir -p %s" % (pth, os.path.dirname(pth) or "."))
                added += 1

    # 规则 4：头文件缺失 -> 通常是依赖未选
    hdrs = re.findall(r"fatal error:\s*([A-Za-z0-9_/.\-]+\.h):\s*No such file", errors)
    for h in sorted(set(hdrs)):
        lines.append("echo '[fix] 头文件缺失 %s' " % h)
        if "linux/" in h and "unaligned" in h:
            # 7.6.7.3 是 tarball 模式，源码在 build_dir，不在仓库 src/ 下
            lines.append("sed -i 's|#include <linux/unaligned.h>|#include <asm/unaligned.h>|' "
                         "/workdir/openwrt/build_dir/target-aarch64_cortex-a53_musl/linux-mediatek_filogic/mt_wifi/mt_wifi/include/os/rt_linux.h 2>/dev/null || true")
            lines.append("sed -i 's|#include <linux/unaligned.h>|#include <asm/unaligned.h>|' "
                         "$(find /workdir/openwrt/build_dir -path '*mt_wifi/include/os/rt_linux.h' -print -quit) 2>/dev/null || true")
        added += 1

    # 规则 5：undefined reference -> 关闭冲突或补依赖
    if "undefined reference" in errors:
        syms = re.findall(r"undefined reference to [`']([^'`]+)'", errors)
        for s in syms[:10]:
            if "eeprom" in s:
                lines.append("echo '[fix] 确认 wifi_utility eeprom 后端已链接'")
                lines.append("grep -q mt_wifi_eeprom.o target/linux/mediatek/files-6.6/drivers/net/wireless/wifi_utility/Makefile || "
                             "echo 'obj-y += mt_wifi_eeprom.o' >> target/linux/mediatek/files-6.6/drivers/net/wireless/wifi_utility/Makefile")
        added += 1

    if added == 0:
        lines.append("echo '[fix] 未识别错误模式，仅执行 make defconfig 重试'")
        lines.append("make defconfig")
        added += 1

    lines.append("")
    lines.append("echo '[fix] 修复完成'")
    return "\n".join(lines) + "\n", added


def run_once(repo, branch):
    print("=" * 80)
    print("检查通道:", repo, branch)
    sha = branch_sha(repo, branch)
    if not sha:
        print("  通道分支不存在，等待 runner 创建")
        return False
    files = read_tree(repo, sha)

    sp = "ci-state/status.json"
    if sp not in files:
        print("  尚无 status.json，编译尚未开始")
        return False
    status = json.loads(read_file(repo, files[sp]["sha"]))
    print("  phase=%s round=%s rc=%s ts=%s" % (
        status.get("phase"), status.get("round"), status.get("exit"), status.get("ts")))

    if status.get("phase") != "waiting_fix":
        print("  不需要修复")
        return False

    ep = "ci-state/errors.txt"
    if ep not in files:
        print("  缺少 errors.txt")
        return False
    errors = read_file(repo, files[ep]["sha"])
    dp = "ci-state/current.diff"
    diff = read_file(repo, files[dp]["sha"]) if dp in files else ""

    print("\n--- errors.txt (前 40 行) ---")
    for l in errors.splitlines()[:40]:
        print("   ", l)

    fix, n = analyze(errors, diff)
    print("\n生成 FIX.sh (%d 条规则):" % n)
    for l in fix.splitlines():
        print("   ", l)

    if "ci-state/FIX.sh" in files:
        old = read_file(repo, files["ci-state/FIX.sh"]["sha"])
        if old == fix:
            print("  FIX.sh 已提交且与当前相同，跳过")
            return False
    c = put_file(repo, branch, "ci-state/FIX.sh", fix)
    print("\n  已推送 FIX.sh, commit:", c[:12])
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default="TTNT323/Actions-OpenWrt-24-new")
    ap.add_argument("--branch", default="ci-debug")
    ap.add_argument("--once", action="store_true")
    ap.add_argument("--watch", type=int, default=0, help="轮询间隔秒数")
    a = ap.parse_args()
    auth()

    if a.once:
        return 0 if run_once(a.repo, a.branch) else 1

    while True:
        try:
            run_once(a.repo, a.branch)
        except Exception as e:
            print("ERR:", repr(e)[:200])
        time.sleep(a.watch or 60)


if __name__ == "__main__":
    sys.exit(main())
