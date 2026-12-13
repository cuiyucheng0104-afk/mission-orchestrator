#!/usr/bin/env bash
# 四个脚本的流程自检：用假的 agy 和 gh 顶替真程序，不花任何额度；codex-worker 用假的 codex，不调用真程序。
# 用法：bash multi-model/tests/selftest.sh      全部通过退出码 0
# 依赖：bash、git、jq、tar、shasum、python3。只在 macOS 上跑过。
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

echo "codex-worker（假 codex）"
run codex-worker "$S/repo" x >/dev/null 2>&1; ok "写模式拒绝主检出，退出码 65" '[[ $? -eq 65 ]]'
run codex-worker "$S/src" x >/dev/null 2>&1;  ok "写模式拒绝非 git 目录，退出码 65" '[[ $? -eq 65 ]]'
run codex-worker >/dev/null 2>&1;             ok "缺参数，退出码 64" '[[ $? -eq 64 ]]'
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && echo 有挡合并的问题 >"$2"; shift; done\n' >"$S/fb/codex"; chmod +x "$S/fb/codex"
cw(){ PATH="$S/fb:$BIN:$PATH" CODEX_RUNS="$S/cx" "$@"; }; L="$S/cx/reviews.tsv"
cw codex-worker --review "$S/g" x >/dev/null 2>&1; ok "第一轮审查放行" '[[ $? -eq 0 ]]'
cw codex-worker --review "$S/g" x >/dev/null 2>&1; ok "第二轮放行，账本两行都记了目录和轮数" '[[ $? -eq 0 ]] && [[ "$(cut -f3 "$L" | tr "\n" " ")" == "1 2 " ]] && [[ "$(grep -c "/g	" "$L")" == 2 ]]'
cw codex-worker --review "$S/g" x >/dev/null 2>"$S/err"; ok "同一天同一目录第三轮拒绝，退出码 75，提示摆给负责人，不记账" '[[ $? -eq 75 ]] && grep -q 摆给负责人 "$S/err" && [[ "$(wc -l <"$L" | tr -d " ")" == 2 ]]'
cw codex-worker --review "$S/wt" x >/dev/null 2>&1; ok "换一个目录不受影响" '[[ $? -eq 0 ]]'
CODEX_REVIEW_OWNER_OK=1 cw codex-worker --review "$S/g" x >/dev/null 2>&1; ok "负责人同意后可加审，账本注明" '[[ $? -eq 0 ]] && grep -q "	3	.*负责人同意加审" "$L"'

echo "merge-gate（假的 gh，不联网）"
printf '#!/bin/sh\npwd >"$PROBE/ghcwd"; echo "$*" >"$PROBE/ghargs"; cat "$PROBE/pr.json"\n' >"$S/fb/gh"; chmod +x "$S/fb/gh"; mkdir -p "$S/runs/codex" "$S/sub"
gate(){ rm -f "$S/ghargs" "$S/ghcwd"; jq -n --arg c "$1" --arg d "$S" '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}' | PATH="$S/fb:$PATH" AGENT_RUNS="$S/runs" "$BIN/merge-gate" 2>"$S/err"; }
pr(){ jq -n --arg b "$1" --arg p "$2" --argjson n "$3" '{number:7,body:$b,files:[{path:$p,additions:$n,deletions:0}]}' >"$S/pr.json"; }
NL=$'\n'
FULL="## 验收标准${NL}能登录${NL}## 实跑验收${NL}通过${NL}审查存档：r1-review.md"
pr "" src/a.ts 500
gate "git status";                  ok "不是合并命令，放行" '[[ $? -eq 0 ]]'
gate "git merge feature";           ok "git merge 不归它管，放行且没去查" '[[ $? -eq 0 && ! -e "$S/ghargs" ]]'
gate "gh pr merge 7 --squash";      ok "成块改动、说明是空的，拦下并列出三项" '[[ $? -eq 2 ]] && [[ $(grep -c "^- " "$S/err") -eq 3 ]]'
gate 'for n in 1 2; do gh pr merge $n; done'; ok "目标是变量，拦下" '[[ $? -eq 2 ]]'
gate "cd sub${NL}gh pr merge 7 --squash";     ok "分两行写的合并，照样拦下，并且在 cd 后的目录里查" '[[ $? -eq 2 && "$(cat "$S/ghcwd")" == */sub ]]'
gate "cd sub&&gh pr merge 7";       ok "运算符紧贴着写，照样拦下" '[[ $? -eq 2 ]]'
gate "(gh pr merge 7)";             ok "放在括号里，照样拦下" '[[ $? -eq 2 ]]'
gate "FOO=1 gh pr merge 7";         ok "带环境变量前缀，照样拦下" '[[ $? -eq 2 ]]'
gate "gh pr merge 7 --squash; gh pr view 8 --repo other/repo"; ok "后一条命令的 --repo 不会串进来" '[[ $? -eq 2 ]] && ! grep -q other/repo "$S/ghargs"'
gate "gh pr merge 2>&1 | tail";     ok "2>&1 不会被当成编号" '[[ $? -eq 2 ]] && ! grep -q "view 2" "$S/ghargs"'
gate "gh pr merge 7 > merge.log 2>&1"; ok "编号后面接重定向，编号不丢" '[[ $? -eq 2 ]] && grep -q "view 7" "$S/ghargs"'
gate "# 合并${NL}cd sub # 切目录${NL}gh pr merge 7"; ok "前面有注释行，照样拦下" '[[ $? -eq 2 ]]'
gate "echo PR#7 && gh pr merge 7";  ok "词中间有 #，照样拦下" '[[ $? -eq 2 ]]'
gate "gh pr -R o/r merge 7";        ok "选项夹在 pr 和 merge 中间，照样拦下并带上仓库" '[[ $? -eq 2 ]] && grep -q "view 7 --repo o/r" "$S/ghargs"'
gate "gh -R o/r pr merge 7";        ok "仓库写在 pr 前面，照样拦下并带上仓库" '[[ $? -eq 2 ]] && grep -q "view 7 --repo o/r" "$S/ghargs"'
gate "gh pr list --state merged";   ok "gh 的其他子命令，放行且没去查" '[[ $? -eq 0 && ! -e "$S/ghargs" ]]'
gate "git commit -m 'a # b' && gh pr merge 7"; ok "引号里有 #，照样拦下" '[[ $? -eq 2 ]]'
gate 'FOO="a b" gh pr merge 7';     ok "环境变量的值带空格，照样拦下" '[[ $? -eq 2 ]]'
gate "echo ok # 之后再跑 gh pr merge 7"; ok "注释里提到，放行" '[[ $? -eq 0 ]]'
gate "echo 之后再跑 gh pr merge 7"; ok "只是文本里提到，放行" '[[ $? -eq 0 ]]'
gate "cat <<'EOF' > doc.md${NL}Don't bypass${NL}cd /tmp && gh pr merge 7${NL}EOF"; ok "heredoc 正文里提到，放行" '[[ $? -eq 0 && ! -e "$S/ghargs" ]]'
gate "gh pr merge --help";          ok "看帮助，放行" '[[ $? -eq 0 ]]'
gate "gh pr merge 7 --disable-auto"; ok "取消自动合并，放行" '[[ $? -eq 0 ]]'
pr "" src/a.ts 50;   gate "gh pr merge 7"; ok "小改动，放行" '[[ $? -eq 0 ]]'
pr "" docs/a.md 900; gate "gh pr merge 7"; ok "只改文档，放行" '[[ $? -eq 0 ]]'
pr "" bin/tool 300;  gate "gh pr merge 7"; ok "没有扩展名的脚本算代码，拦下" '[[ $? -eq 2 ]]'
pr "" LICENSE 300;   gate "gh pr merge 7"; ok "LICENSE 不算代码，放行" '[[ $? -eq 0 ]]'
pr "$FULL" src/a.ts 500
gate "gh pr merge 7";               ok "写了存档名但文件不存在，拦下" '[[ $? -eq 2 ]]'
echo "有挡合并的问题" >"$S/runs/codex/r1-review.md"
gate "gh pr merge 7";               ok "审查结论不是能合并，拦下" '[[ $? -eq 2 ]]'
echo "能合并" >"$S/runs/codex/r2-review.md"
pr "$FULL${NL}审查存档：r2-review.md" src/a.ts 500
gate "gh pr merge 7";               ok "审了两轮，看最后一条存档，放行" '[[ $? -eq 0 ]]'
gate "cd ~ && gh pr merge 7 --repo o/r --squash"; ok "三项齐全，放行，并带上 --repo" '[[ $? -eq 0 ]] && grep -q "repo o/r" "$S/ghargs"'
MERGE_GATE_LINES=abc gate "gh pr merge 7"; ok "行数门槛写错时按 200 算，不崩" '[[ $? -eq 0 ]]'
mkdir -p "$S/runs/agy"; echo "有挡合并的问题" >"$S/runs/agy/g1-plan.md"
pr "$FULL${NL}审查存档：g1-plan.md" src/a.ts 500
gate "gh pr merge 7";               ok "不是 codex-worker 出的存档，只查文件在不在" '[[ $? -eq 0 ]]'

echo "通过 $pass，失败 $fail"; [[ $fail -eq 0 ]]
