# Memory Collision Engineering

**把 AI 的记忆从"聊天记录"变成"可审计的工程资产"。**

一个 AI Agent 用久了会积累经验——但经验存在对话里，关掉窗口就没了；存在向量库里，你不知道它到底学到了什么，也没法验证。本项目提供一套**纯本地 Markdown + 可执行校验**的知识库结构：让 AI 的长期记忆变成可版本控制、可校验、可交接、可复现的工程资产。

> 这不是一个"AI 记忆插件"。它是一套**让任何 AI Agent 都能长记性、并且你能验它没长歪**的 SOP。
>
> 名字里的 **collision（碰撞）** 指本项目最核心也最容易被忽略的机制：**当两条经验给出不同做法时，冲突必须当场显形、由权重裁决、并留痕**——而不是让 Agent 私下处理掉。

---

## 为什么需要它

用 AI 干长期项目时，你迟早会遇到这六个问题：

| 问题 | 常规做法的死法 | 本项目的解法 |
|---|---|---|
| 经验积累在哪 | 散落在几十个对话窗口，找不回来 | 四层库 + 索引，30 秒扫完 |
| 怎么知道 AI 真的学到了 | 问它"你还记得吗"，它说记得 | `validate.ps1` 机器校验，PASS 才算数 |
| 经验有没有在生效 | 不知道，只是在写日记 | `uses / wins / losses / weight` 计分 + 归因 + 使用记录 |
| 待办会不会烂尾 | 写完就没人管 | 每条待办强制带「有效期至」+「到期动作」 |
| AI 给的结论能不能信 | 只能靠感觉 | 核心结论强制附「待外部校验」清单 |
| 换个人接手 | 从零开始 | 结构、协议、校验脚本全部在仓库里 |

---

## 四层结构

```
vault/
├─ 10-经验库/          EXP-xxxx  任务中沉淀出的方法、规则、策略（带权重）
├─ 20-主人资料库/      X-xxx    对使用者的长期认知（区分事实/推断）
├─ 30-记忆库/          S-xxxx   每日记忆、周期复盘、里程碑（索引与摘要）
├─ 90-判断/            SA-xxx   standing answer：已沉淀的结论页（只双链，不产生新事实）
├─ scripts/            校验 / 记账 / 索引重建 / 关键词检索与查重 / 提交门禁（零依赖）
├─ docs/               接入协议、库规范、定级规则、账目一致性说明
└─ .dsh/               条目模板（系统文件，不入内容层）
```

**为什么是四层不是三层？**

前三层按**内容归属**分（这是经验 / 这是关于你的 / 这是发生过的事）。第四层 `90-判断/` 按**认知状态**分——它是"已经想明白了、以后直接引用"的结论页。

这四层对应四种不同的读写规则：

- `EXP-` 会被**改**（权重升、降、废弃）
- `X-` 会被**追加**（新证据修正旧结论，但旧条目保留并标注）
- `S-` 会被**追加**（记忆只增不减，但过期待办要清）
- `SA-` 会被**直接覆盖**（结论变了就改，不留历史——纯本地 markdown，追加式在量大后会拖垮读取效率）

---

## 快速开始

```bash
git clone <your-repo-url>
cd memory-collision-engineering

# 1) 校验内置示例库（应该 PASS）
pwsh ./scripts/validate.ps1 -Vault ./examples/示例库

# 2) 初始化你自己的库
pwsh ./scripts/init.ps1 -Path ./my-vault

# 3) 之后每次改动都跑一遍
pwsh ./scripts/validate.ps1 -Vault ./my-vault

# 4) Backfill a use: appends an event line; counts/weight are recalculated by build-index
pwsh ./scripts/record-use.ps1 -Vault ./my-vault -Id EXP-0001 -Star 4 -Attribution 方法有效 -Hit 采用

# 5) Rebuild the derived index from event lines (entries keep no count/weight cache)
pwsh ./scripts/build-index.ps1

# 6) Local keyword recall: rank candidates by the task question (read-only, lexical match)
pwsh ./scripts/semantic-search.ps1 -Vault ./my-vault -Query "how to pick a third-party library" -TopK 5

# 7) Local keyword dup-check: flag entries that overlap in scenario/practice
pwsh ./scripts/semantic-dupcheck.ps1 -Vault ./my-vault
```

Windows PowerShell 5.1 用户若被执行策略拦住：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1
```

---

## 校验器检查什么

`scripts/validate.ps1` 把硬约束变成机器可判定的检查，退出码 `0` = 通过，`1` = 有错。

| # | 检查项 | 级别 |
|---|---|---|
| 1 | 四层目录存在；文件不得落在未归类目录 | ERROR |
| 2 | 命名规范：`EXP-四位` / `X-三位` / `S-YYYY-MM-DD` / `SA-主题`；id 与文件名一致 | ERROR |
| 3 | frontmatter 必填字段、枚举合法（`grain` / `confidence` / `status`）；事件行重算的 `wins/losses ≤ uses`；`weight=0` 必须处于待评级/待废弃 | ERROR |
| 4 | `SA-` 页必须双链指回 `EXP-`/`X-`/`S-`（SA 页不得凭空产生新事实） | ERROR |
| 5 | 待办必须带「有效期至」+「到期动作」 | WARNING |
| 6 | `X-` 正文首个内容行必须以 `X` 开头 | ERROR |
| 7 | 经验段落：`适用场景`/`做法`/`证据` 必填；`反例与失效条件` **仅 rule/principle 必填**；候选条目双链来源 `S-` 记忆；条目已登记进索引；无标题高相似重复 | WARNING |
| 8 | 时效复核：超 90 天未复核、`valid_until` 过期、成熟条目超 180 天未使用、候选滞留超 30 天 | WARNING |
| 9 | **Derived-index drift**: index (`build-index.ps1` output) disagrees with the event-line recount | WARNING (rebuild with `build-index.ps1`) |
| 10 | **Grading provenance**: `graded_by` ∈ {默认, 主人}; a 主人-graded entry must not still read 待评级; a 默认 grading older than 14 days gets a review reminder | ERROR / WARNING |

**校验与门禁的分工**：`validate.ps1` 是体检器——结构、枚举、事件行解析错误、自相矛盾报 **ERROR**，索引与重算不符这类可重建漂移报 **WARNING**，WARNING 不阻断。`scripts/pre-commit.ps1` 是阻断层：编码门禁 → `build-index.ps1 -Check`（索引必须与重算一致）→ validate（仅 ERROR 阻断）；钩子由 `scripts/install-hooks.ps1` 安装。

> **Regression test.** A validator proves the vault is clean today, but it does not prove a dirty vault would be caught. `scripts/test-accounting.ps1` injects six classes of accounting error into a throwaway vault and asserts the validator catches every one. See [docs/账目一致性.md](docs/账目一致性.md).

CI（`.github/workflows/validate.yml`）在每次 push / PR 上跑示例库与初始化产物的 Strict 校验，外加账目回归测试。

---

## 核心机制

### 1. 经验有权重、有归因、会淘汰

每条经验带 `importance`（A1–A10）、`confidence`（单次有效 / 多次复现 / 稳定成熟）；`weight`（当前分）、`uses/wins/losses`（使用计分）由事件行重算，只进派生索引，不缓存进条目 frontmatter。

**Grading has a default.** `importance` is scored on four axes — generality, originality, cost of getting it wrong, trigger frequency (1–3 each, total 3–12 → A1–A10). If the human hasn't graded an entry, the system supplies a suggested grade with `graded_by: 默认`, shown in the index as `L7(默认)`. **The `(默认)` marker is never omitted** — without it, nobody can tell three months later whether that A7 was a human decision or a machine guess. Once the human grades it, `graded_by` becomes `主人` and the marker disappears; the human always wins, no averaging. A default grading older than 14 days triggers a review reminder. See [docs/定级定星规则.md](docs/定级定星规则.md).

- 用完先判**归因**：只有「方法有效」才按星级动权重；执行偏差、情境不匹配、外部因素只记结果，不惩罚经验本身。
- 正向效果：「方法有效」且星级 ≥3 才 `weight += 星级`；≤2 星为弱有效，不加权、不计负场。当前归因枚举无负向桶，`losses` 恒为 0（字段保留供未来扩展）。
- 胜率 = `wins / uses`；样本少给低置信度，不凭一次成功打高分。
- **权重刻意不设上限**：只用于条目间相对排序，保留长期积累感，不做绝对值封顶；陈旧高分由时间衰减抑制。衰减按事件日期逐段重放：相邻两次事件间隔超 90 天，每满 90 天存量 `×0.9`（向下取整，下限 0），段间叠加；最后一次事件之后不再衰减，重算不引用当前日期，同一批事件结果恒定。衰减只动权重，不计胜负。校验器另保留 90 天未复核、180 天未使用的时效提醒。
- `weight = 0` → 进入 `待废弃`，移入 `99-待废弃/`，**由人决定删还是留**。

**关键点：规则只增不减的库会变成垃圾场。** 半年后你的规则数量没变少、但每条都变准了，说明这套机制成了；规则数量翻了三倍，说明你只是在收集，没在学。

### 2. 状态晋升流水线

```
待评级 ──有来源双链 + 人工确认──> 已验证 ──人工复核成熟──> active ──weight=0──> 待废弃 ──人决定──> 已归档/删除
```

- `待评级 → 已验证`：**有来源记忆双链 + 使用者人工确认**。不用 `uses` 当门槛——候选条目本就不该被当方法执行，用次数卡它会死锁。
- `已验证 → active`：`uses ≥ 5` 且近 90 天胜率稳定，经人工复核确认（此时才参考次数，因为它确实在被使用）。
- 晋升后 `weight` 必须为正且有 `last_validated`；Agent 不自行定 A 级，候选滞留超 30 天会被提示处理。

### 3. 冲突当场亮出来

两条经验对同一决策给出不同做法时，按 `weight` 高者优先执行，并：

1. 在回复中**当场**向使用者展示（双方 id、权重、采用了哪条、为什么）
2. 追加到 `10-经验库/碰撞记录/YYYY-MM-DD.md`（按日分片，与每日记忆同构）
3. 任务结束后回填执行结果与**复盘结论**：裁决是否正确、哪条被修正

**不事后悄悄处理。** 这是经验库能不能保持可信的关键。

### 4. 颗粒度分层

每条经验标 `grain`：`tactic`（战术步骤）/ `rule`（可复用规则）/ `principle`（高层原则）。多次同类战术成功后向上抽象，上层条目双链回溯下层，不悬空。

### 5. 去重合并

建条目前先按 `tags`、触发词、`aliases` 查重；相似条目并入旧条目，保留历史使用记录。校验器对标题高相似的条目给 WARNING；`semantic-dupcheck.ps1` 再补一路正文内容级比对，覆盖「标题不同但做法/场景重合」的字面重复。

### 5.1 本地关键词召回与查重（可选增强，零依赖）

这一层是**只读增强**，不改账、不参与计分：`semantic-search.ps1` 按任务问题给候选排序，`semantic-dupcheck.ps1` 给疑似重复对告警。

- **能力边界（先看清）**：它基于标题 / 标签 / 正文分段的本地 Jaccard 字面相似度加权组合，本质是**关键词/字面匹配，不是向量语义理解**；擅长字面与标签重合的匹配，对纯近义表述覆盖有限。脚本名虽含 semantic，但当前不提供向量检索能力。
- **真向量 embedding**：仅预留接口位，未实现；如后续引入本地小模型，应保持"候选排序权由协议的适用性过滤与权重裁决收回"这一边界，不把向量相似度直接当成经验是否可用的依据。

### 6. 待办会自己过期

所有「未闭环 / 明日 / 待外部校验」段落里的每条待办，必须带两个字段：

```markdown
- 主人给 EXP-0007 定 A 级。| 有效期至 2026-12-10 | 到期动作：升级
```

`有效期至` 超过即失效；`到期动作` ∈ `转EXP候选 | 关闭 | 升级 | 删除`。

**来源**：借鉴了 Hy-Memory 的 L7「意图带有效期」层设计——待办不是记录，是**会过期的承诺**。

### 7. 重要结论必须外部校验

涉及金额、政策、代码、配置的关键结论，输出时强制附一段：

```markdown
---
【待外部校验核心结论】
1. 核心数字与出处
2. 关键逻辑链条
3. 最容易错的那一条
---
```

**目的是防止"AI 自说自话自洽"。** 判断可以是我的，但必须可被独立核对。

### 8. Standing Answer 页

`90-判断/` 下的页是"已经想明白的答案"，特点是：

- 内容**全部双链指回** `EXP-`/`X-`/`S-`，自身不产生新事实
- **直接覆盖**，不留历史（旧文不保留，效率优先）
- 每周至少 refine 一页；超过 60 行就拆页或提炼成 `EXP-`

---

## 给 AI Agent 的接入协议

把 [`docs/AGENT_PROTOCOL.md`](docs/AGENT_PROTOCOL.md) 里的规则粘进你的 Agent 规则文件（Claude Code / DSH / Cursor 等），核心是：

**任务开始前**
1. 读 `20-主人资料库/X-001`、`X-002`
2. 扫 `10-经验库/_索引.md`，先查重，命中场景才读全文；多条适配按 weight 排序
3. 读最近 3 天 `30-记忆库/每日/S-*.md`
4. 在回复开头告知命中了哪条经验

First pick a tier: **L0** lightweight tasks (single-step lookup, format conversion, small fix) only scan the index and log a hit — no scoring, no daily memory, no candidate entry. **L1** heavyweight tasks (multi-step, cross-file, trade-off) go through the full hook flow:

**任务进行中**
- 冲突 → 当场弹出碰撞提示
- 不适用 → 记"不适用+原因"，不改权重
- 无匹配 → 不硬套，不写使用记录

**任务结束后**
1. Call `record-use.ps1` to append an event line; counts and weight are recalculated by `build-index.ps1` into the derived index only (only 方法有效 with star ≥3 moves weight; entries keep no cache)
2. 写当日 `S-YYYY-MM-DD.md`
3. 新方法 → 建 `EXP-XXXX-待评级.md`（**不要自己定 A 级**，证据双链来源记忆，先查重）
4. 跑 `build-index.ps1` 重建索引，再跑 `validate.ps1`；装上钩子后 commit 自动过 `scripts/pre-commit.ps1` 门禁（仅 ERROR 阻断），PASS 了再 git commit

完整协议见 [`docs/AGENT_PROTOCOL.md`](docs/AGENT_PROTOCOL.md)，字段与状态机约定见 [`docs/库规范.md`](docs/库规范.md)。

---

## Use it together with Obsidian

The vault is a plain Markdown folder and can be opened directly as an Obsidian library. The two tools cover different sides:

- **Obsidian**: browse entries and memories, inspect the backlink graph and tag panels; do weekly reviews and human grading inside Obsidian.
- **This project**: the four-layer structure, use scoring, collision log, state machine, and validator keep the books consistent, conflicts visible, and entries disposable.
- The `[[EXP-0001]]` / `[[S-YYYY-MM-DD]]` links match Obsidian's native link syntax, so entry links show up directly in the graph view.
- `.obsidian/` local state is gitignored; sync happens through Markdown files only.

Workflow: read and edit conclusions in Obsidian; the Agent reads/writes files and runs `record-use.ps1` / `validate.ps1` per the protocol. Both sides operate on the same Markdown files — no extra sync layer.

---

## 与主流方案的差别

| 方案 | 存储 | 可审计 | 可验证 | 可版本控制 | 成本 |
|---|---|---|---|---|---|
| 对话历史 | 平台内存 | ✗ | ✗ | ✗ | 免费但会丢 |
| 向量库 / RAG | 向量 + 原文 | 部分 | ✗ | ✗ | 要 embedding 服务 |
| 纯 Markdown 笔记 | 文件 | ✓ | ✗ | ✓ | 免费但会烂尾 |
| **本项目** | 纯 Markdown | ✓ | ✓ | ✓ | **零成本、零依赖** |

**核心差异：校验器。** 别的方案让你相信 AI 记对了；这个方案让你能**审计**它记没记对（结构、账目、溯源可核对）。

---

## 能力边界与运行假设

为避免把"流程可信"误读成"内容可信"，这里把边界讲清楚：

- **校验器是格式与账目守门员，不是内容审计员。** `validate.ps1` 检查目录结构、命名、frontmatter 枚举、事件行重算、双链存在性、时效与派生索引一致性；它**不判断经验内容本身对不对**。一条读起来很顺的幻觉，只要格式合规、账目平，校验器照样放行。经验结论是否成立，仍靠「待外部校验」清单与人工复核兜底。
- **单机单人，不支持多人共写同一份记忆库。** 脚本无文件锁、无权限体系、无实时协同；定位是单人在一台机器上使用。记账脚本仅带乐观锁（写入前比对文件指纹，期间被并发改动会中止不覆盖），不提供完整的多写入者并发控制；多 Agent 并行写、或多人同时编辑同一库仍可能出现 Markdown 冲突。注意区分：本仓库的脚本、规范与文档接受外部通过 GitHub fork / PR 共建；但记忆库内容本身不是为多人同时维护设计的，也不提供多人协作写库能力。
- **检索层是关键词字面匹配。** 见 §5.1：当前基于本地 Jaccard 字面相似度，不是向量语义理解。
- **阈值是先验设计，未做实证标定。** 90 天衰减、14 天复核提醒、30 天候选滞留、180 天未使用、0.85 标题查重等参数写死在脚本里，属合理先验，尚未有实验数据证明它们让判断更准。

---

## 设计来源

本项目的几条机制不是凭空设计的，各有出处：

- **校验强制化** → 结构化知识的可判定性原则
- **权重淘汰** → 经验库的收敛原则（只留真正生效的规则）
- **待办有效期** → Hy-Memory（腾讯混元）的 L7「意图带有效期」层设计
- **Standing Answer 双链** → Hindsight 的 Observations 层：新证据只 refine 不覆盖
- **"先查活跃开源项目再自研"** → 见 `EXP-0001`

---

## 跨平台与 BOM 约束

脚本在 **Windows PowerShell 5.1**、**PowerShell 7**、**Linux (ubuntu-latest)** 下均可运行：

- 路径一律用 `Join-Path` 逐段拼接，不硬编码 `\` 或 `/`
- 文本读写显式指定 UTF-8 **无 BOM**（`System.IO.File::WriteAllText` / `ReadAllText`），避免 frontmatter 解析受 BOM 干扰
- 校验器对**带 BOM** 的历史文件也容错

### ⚠️ 但 `.ps1` 脚本本身必须是 UTF-8 **with** BOM

Windows PowerShell 5.1 会把**无 BOM 的 UTF-8** 当系统 ANSI 代码页（简体中文 Windows 上是 GBK）读取：中文注释和字符串变成乱码，**在解析阶段就失败**。

```
$ValidStatus = @('寰呰瘎绾?, '宸查獙璇?', ...)   ← 中文被当 GBK 读
Unexpected token ... Missing argument in parameter list
```

PowerShell 7 默认按 UTF-8 读，所以 **CI 是绿的、你本机的 5.1 却崩** —— 最坏的一种分裂。

防护：

1. `scripts/check-bom.ps1` 作为 CI 门禁（**纯 ASCII 编写**，所以它自己在无 BOM 时也能跑出清晰报错，而不是乱码崩溃）
2. `.vscode/settings.json` 已把 `.ps1` 编码固定为 `utf8bom`
3. 提交前本地跑：`pwsh ./scripts/check-bom.ps1`

CI 用 `ubuntu-latest`，其 runner 自带 PowerShell 7（`shell: pwsh`），无需安装。

---

## 贡献

欢迎改进脚本、规范与文档；提 Issue / PR 前请先读 [CONTRIBUTING.md](CONTRIBUTING.md)。需要注意：仓库代码与规范接受外部共建，但记忆库内容定位单机单人，不支持多人共写同一库（见「能力边界与运行假设」）。

## License

MIT — 见 [LICENSE](LICENSE)。

示例库中的条目为演示内容，可自由替换为你自己的真实经验。
