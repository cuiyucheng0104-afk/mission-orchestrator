# 多模型协同：Claude 总调度，Gemini 顾问，GPT 执行与审查

一套让三家模型分工干活、互相检查的做法。你只做两件事：说需求、拍板。

这里放的是在一台 Mac 上配好并实测过的全部东西：规则文件、五个命令、四份提示词、一个自检脚本。

- 实测日期：2026-11-30
- 实测版本：Claude Code、Antigravity CLI（`agy`）1.5.5、Codex CLI 0.171.0，macOS

## 思路从哪来

- 分工和规则文件主体参考了一篇公开文章（[原文](https://x.com/i/status/2124680457623425334)）。作者在文中公开了自己的规则文件并说可以复制使用。文章只公开了规则，没有公开脚本，这里的脚本是照文中的描述自己写的。
- 任务简报三要素（负责什么、不许碰什么、做到什么算完）、验证者要换模型、swarm 的用法，来自 Movez 的文章 [Gemini 4 Neon: Build an AI Agent team…](https://x.com/0xMovez/status/2125577359269019791)。
- 从本仓库原有的 mission-orchestrator 里留下的几条：先找根因并质疑问题定义、推二三阶影响、读 Git 历史再删代码、同错两次就停、结论靠实测、不自己审自己。

## 三个模型各干什么

| 角色 | 谁 | 干什么 | 为什么是它 |
|---|---|---|---|
| 总调度 | Claude（Claude Code） | 听懂需求、拆任务、派活、验收、前端和视觉、汇报 | 沟通够用，能自己查代码跑命令；毛病是容易改不全 |
| 顾问 | Gemini（`agy`） | 大方案独立出一份；改界面文案和交互 | 点子多、文案好；但判断出错多，所以默认只读 |
| 执行与审查 | GPT（Codex） | 写接口已定死的后端模块；合并前只读审查 | 最严谨；但需求写错它也照做，所以只给定死的活 |

## 一件事怎么走

1. 你说需求。小事 Claude 直接做完。
2. 大方案出两份：Claude 一份，Gemini 独立一份（只给它你的原话和必要背景，不给 Claude 的草稿）。Claude 核实后合成一份，写明采纳了谁的、没采纳的为什么。
3. 你拍板。成块的功能动手前，Claude 先写一页验收标准（使用者能看到、能实测的结果），之后派活、审查、验收都只按这一页判。
4. 前端和文案 Claude 做，文案和交互再请 Gemini 改一遍，Claude 对照实际功能核实后采纳。
5. 成块的后端派给 Codex。Claude 先定接口和验收标准；Codex 写完，Claude 读全部改动、自己重跑测试。
6. 合并前换个模型审。只有会算错钱、丢数据、越权、发错消息、让发布出事故的问题才挡合并，其他只算建议。最多两轮，第三轮审查脚本会拒绝。另起一个没看过实现过程的代理照验收页把成品实际用一遍，有一条没通过就不合并。
7. 合并、上线、核实线上结果，向你汇报。

## 五个命令

都在 `bin/` 里。每次调用的回答存档在 `~/.agent-runs/`。

| 命令 | 作用 | 它能动什么 |
|---|---|---|
| `agy-ask <目录> "任务"` | Gemini 独立出方案 | 只能读一份副本 |
| `agy-ask --copy <目录> "任务"` | Gemini 改文案和交互 | 同上 |
| `agy-ask --swarm <目录> "任务"` | Gemini 拆成几条线并行审查，带验证者 | 同上 |
| `agy-goal <工作树> <提示词文件>` | Gemini 照提示词改代码并提交 | 只能改独立工作树 |
| `codex-worker <工作树> "任务"` | Codex 写后端模块 | 只能改独立工作树，不联网、不提交 |
| `codex-worker --review <目录> "范围"` | GPT 审查 | 什么都不能改；同一天同一目录第三轮直接拒绝，每轮记在 `~/.agent-runs/codex/reviews.tsv` |
| `merge-gate` | 合并前的硬检查，接成 Claude Code 的钩子 | 只读；不合格就拦下这次合并 |

`agy-goal` 和 `codex-worker` 都支持 `--resume <会话ID>` 接着做，并且拒绝在主检出里干活，必须先 `git worktree add`。

## 安装

前提：已装好并各自登录过 Claude Code、`agy`、`codex`，另外要有 `git`、`jq`、`python3`、`gh`。

```bash
cp multi-model/bin/* ~/.local/bin/ && chmod +x ~/.local/bin/agy-ask ~/.local/bin/agy-goal ~/.local/bin/codex-worker ~/.local/bin/merge-gate
mkdir -p ~/.claude/prompts && cp multi-model/prompts/*.md ~/.claude/prompts/
bash multi-model/tests/selftest.sh
```

再做三件事：

- 把 `WORKER-RULES.template.md` 追加到 `~/.codex/AGENTS.md` 和 `~/.gemini/GEMINI.md`，让 Codex 和 Gemini 也知道同一套规矩。
- 在 `~/.claude/settings.json` 的 `hooks.PreToolUse` 里加一项 `{"matcher":"Bash","hooks":[{"type":"command","command":"<merge-gate 的绝对路径>"}]}`。之后 Claude 用 `gh pr merge` 合并代码增删 200 行以上的合并请求时，说明里必须有验收标准、实跑验收和审查存档三项，缺了就合并不了。你本人在终端合并不受影响。
- 想每月自动复盘，就建一个每月 1 日的定时任务，让它照 `prompts/monthly-retro.md` 做。

然后把 `CLAUDE.template.md` 的内容并进你的 `~/.claude/CLAUDE.md`。先看一遍再并：它比多数人的习惯放手得多，写的是"做完直接合并上线，不交回确认"，要先问的只有一张清单。

`bin/` 里脚本默认的模型名（`gemini-4-neon-high`、`gpt-6.2-astra`、`gpt-6.2-sol`）是实测那天能用的。用 `agy models` 和 Codex 的文档核对你自己的，对不上就用环境变量 `AGY_MODEL`、`CODEX_MODEL` 改。

## 四份提示词

在 `prompts/` 里，规则文件写明了什么时候用哪一份。

| 文件 | 什么时候用 | 谁执行 |
|---|---|---|
| `arch-entropy.md` | 给一个代码库做整体架构整理 | Gemini，经 `agy-goal` |
| `ux-simplify.md` | 整体审查并修好使用体验 | Claude，Gemini 当顾问，GPT 审查 |
| `motion-polish.md` | 整体打磨动效 | Claude，Gemini 当顾问，GPT 审查 |
| `monthly-retro.md` | 每月复盘：返工、审查轮数、用量、被纠正次数 | Claude，只读 |

## 实测过什么

- **自检脚本**：`tests/selftest.sh` 共 55 项，用假程序顶替真模型，不花额度。覆盖只读快照、不复制密钥文件、失败时的报错、拒绝主检出、git 配置被改时报警，以及合并检查的放行和拦下。
- **真模型各跑通一次**：Gemini 出方案、改文案、swarm 审查、在工作树里改文件并提交、续跑；Codex 写文件、续跑、只读审查。
- **沙箱**：Gemini 和 Codex 往许可范围外写文件都被系统拒绝。
- **真实需求走到拍板**：拿一个小游戏项目清单里的"中途存档"试跑。Gemini 4 分钟出了方案，引用的行号抽查 5 处全部对得上，其中 4 处是 Claude 的方案没想到的。之后的实现没有继续做。

swarm 和单人模式的对比（同一个任务，审这三个脚本）：

| | 单人 | swarm |
|---|---|---|
| 耗时 | 3 分半 | 16 分半 |
| 发现条数 | 14 | 28 |
| 最严重的几条 | 都找到了 | 都找到了 |
| 自我纠错 | 无 | 验证者打回 5 条 |

小目标上 swarm 多出来的主要是低严重度的边角。只建议在整库审查时用。

## 实测中踩到的坑

这几条都已经写进脚本里了，换机器或升级后要留意：

- **`agy` 无人值守时必须带 `--new-project`。** 不带的话它会挂到上次打开的项目上，读到完全无关的目录。
- **`agy` 1.5.5 无人值守时默认拒绝一切命令**，回答会是空的。脚本用只对当次生效的设置放行命令，命令仍在沙箱里跑。
- **`agy` 的沙箱不拦 `/tmp` 下的写入。** 要审的目录放在家目录下。
- **工作树的 git 记录存在主仓库的 `.git` 里。** 不把它加进 Gemini 的工作区，它在工作树里连 `git status` 都跑不了。
- **Codex 的全局配置可能是完全访问。** 所以不直接调 `codex exec`，一律经 `codex-worker`，它每次都显式指定沙箱。

## 已知的限制

- **合并前的硬检查只在本机、只管 `gh pr merge`。** 参考的那篇原文是在 CI 里强制审查。这里的 `merge-gate` 是 Claude Code 的钩子：本地合并后直接推送、用接口合并、换一台机器，都不经过它。它查的是合并请求说明里有没有三项记录；审查结论只核对 `codex-worker --review` 出的存档，Gemini 的存档只查在不在；验收做得认不认真它查不了。
- **`agy-goal` 让 Gemini 能写主仓库的 `.git`。** 它如果改了里面的配置或钩子，之后在沙箱外跑 git 就会执行其中的命令。脚本会在运行前后比对并报警，但这是事后发现，不是事前阻止。
- **只读快照能被改回可写。** Gemini 改的只是副本，原目录不受影响。
- **`agy-goal` 和 `codex-worker` 默认没有时间上限。**
- **只在一台 macOS 上跑过。** Linux 没试过，自检也没有接进本仓库的 CI。
- **没有量过额度消耗。**
- **对三家模型性格的判断来自几周内的个人体验**，模型更新快，分工过几个月可能要重新看。
- 原文里的浏览器操作通道（另一台机器上的 Codex）没有做。
