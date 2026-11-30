#!/usr/bin/env bash
# 三个脚本的流程自检：用假的 agy 顶替真程序，不花任何额度；codex-worker 只测拒绝路径，不调用 codex。
# 用法：bash multi-model/tests/selftest.sh      全部通过退出码 0
# 依赖：bash、git、jq、tar、shasum。只在 macOS 上跑过。
set -u
BIN="$(cd "$(dirname "$0")/../bin" && pwd)"
S="$(mktemp -d "${TMPDIR:-/tmp}/mm-selftest.XXXXXX")"; trap 'chmod -R u+w "$S" 2>/dev/null; rm -rf "$S"' EXIT
mkdir -p "$S/fb" "$S/runs" "$S/src"; export PROBE="$S"
pass=0; fail=0
ok(){ if eval "$2"; then echo "  通过  $1"; pass=$((pass+1)); else echo "  失败  $1"; fail=$((fail+1)); fi; }
fake(){ printf '#!/bin/sh\n%s\n' "$1" > "$S/fb/agy"; chmod +x "$S/fb/agy"; }      # 换一个假的 agy
run(){ PATH="$S/fb:$BIN:$PATH" AGY_RUNS="$S/runs" "$@"; }
GOOD='{"status":"SUCCESS","response":"假回答","conversation_id":"c-1"}'
G="git -c user.email=t@t -c user.name=t"

echo "agy-ask"
echo "SECRET=1" >"$S/src/.env.local"; echo hello >"$S/src/a.txt"
fake 'pwd >"$PROBE/cwd"; ls -A >"$PROBE/ls"; if touch ./x 2>/dev/null; then echo yes; else echo no; fi >"$PROBE/wrote"; echo '"'$GOOD'"
out="$(run agy-ask "$S/src" 测试 2>/dev/null)"; rc=$?
ok "正常退出并打印汇报路径" '[[ $rc -eq 0 && -f "$out" ]]'
ok "汇报含回答和会话号" 'grep -q 假回答 "$out" && grep -q conversation=c-1 "$out"'
ok "快照里没有 .env*，有普通文件" '! grep -q "\.env" "$S/ls" && grep -q a.txt "$S/ls"'
ok "快照不可写" '[[ "$(cat "$S/wrote")" == no ]]'
ok "运行位置不是原目录，结束后已删除" '[[ "$(cat "$S/cwd")" != "$S/src" && ! -e "$(cat "$S/cwd")" ]]'
ok "原目录没被动过" '[[ "$(ls -A "$S/src" | tr "\n" " ")" == ".env.local a.txt " ]]'
fake "echo '{\"status\":\"ERROR\",\"error\":\"模拟失败\"}'; exit 2"
run agy-ask "$S/src" x >/dev/null 2>"$S/err"; ok "agy 报错退出时，退出码 1 并打出它报的原因" '[[ $? -eq 1 ]] && grep -q 模拟失败 "$S/err"'
fake "echo 不是JSON; exit 1"
run agy-ask "$S/src" x >/dev/null 2>&1; ok "返回的不是 JSON，退出码 1" '[[ $? -eq 1 ]]'
fake "echo '{\"status\":\"SUCCESS\",\"response\":\"\",\"denied_actions\":[{\"action\":\"command\"}]}'"
run agy-ask "$S/src" x >/dev/null 2>&1; ok "回答为空，退出码 1" '[[ $? -eq 1 ]]'
run agy-ask >/dev/null 2>&1; ok "缺参数，退出码 64" '[[ $? -eq 64 ]]'
git init -q "$S/g" && ( cd "$S/g" && echo big >ignored.bin && echo ignored.bin >.gitignore && echo a >tracked.txt && echo gone >gone.txt \
  && git add . && $G commit -qm i && rm gone.txt && echo new >untracked.txt && echo S=1 >.env.local )
fake 'ls -A | tr "\n" " " >"$PROBE/ls"; echo '"'$GOOD'"
run agy-ask "$S/g" x >/dev/null 2>&1
ok "git 仓库只复制没被忽略的文件" '[[ "$(cat "$S/ls")" == ".gitignore tracked.txt untracked.txt " ]]'
fake 'echo "$*" >"$PROBE/args"; echo '"'$GOOD'"
run agy-ask --swarm "$S/src" x >/dev/null 2>&1
ok "--swarm 的指令以 /swarm 开头，并换成组合模型" 'grep -q "^-p /swarm " "$S/args" && grep -q orchestrator "$S/args"'
run agy-ask "$S/src" x >/dev/null 2>&1; ok "每次都带 --new-project 和 --sandbox" 'grep -q -- "--new-project" "$S/args" && grep -q -- "--sandbox" "$S/args"'

echo "agy-goal"
git init -q "$S/repo" && $G -C "$S/repo" commit -q --allow-empty -m init && git -C "$S/repo" worktree add -q "$S/wt" -b t 2>/dev/null; echo p >"$S/p.md"
fake "echo '$GOOD'"
run agy-goal "$S/repo" "$S/p.md" >/dev/null 2>&1; ok "拒绝主检出，退出码 65" '[[ $? -eq 65 ]]'
run agy-goal "$S/wt" "$S/nope.md" >/dev/null 2>&1; ok "提示词文件不存在，退出码 66" '[[ $? -eq 66 ]]'
run agy-goal "$S/wt" "$S/p.md" >/dev/null 2>&1; ok "正常，退出码 0" '[[ $? -eq 0 ]]'
fake "echo '[core]' >> '$S/repo/.git/config'; echo '$GOOD'"
run agy-goal "$S/wt" "$S/p.md" >/dev/null 2>&1; ok "git 配置被改，退出码 3" '[[ $? -eq 3 ]]'
fake "echo x > '$S/repo/.git/hooks/pre-commit'; echo '$GOOD'"
run agy-goal "$S/wt" "$S/p.md" >/dev/null 2>&1; ok "git 钩子被加，退出码 3" '[[ $? -eq 3 ]]'
fake "echo '{\"status\":\"ERROR\",\"error\":\"额度用完\"}'; exit 2"
run agy-goal "$S/wt" "$S/p.md" >/dev/null 2>"$S/err"; ok "agy 报错退出时，退出码 1 并打出原因" '[[ $? -eq 1 ]] && grep -q 额度用完 "$S/err"'

echo "codex-worker（只测拒绝路径）"
run codex-worker "$S/repo" x >/dev/null 2>&1; ok "写模式拒绝主检出，退出码 65" '[[ $? -eq 65 ]]'
run codex-worker "$S/src" x >/dev/null 2>&1;  ok "写模式拒绝非 git 目录，退出码 65" '[[ $? -eq 65 ]]'
run codex-worker >/dev/null 2>&1;             ok "缺参数，退出码 64" '[[ $? -eq 64 ]]'

echo "通过 $pass，失败 $fail"; [[ $fail -eq 0 ]]
