# 贡献指南

感谢你愿意参与改进本项目。本文件说明：哪些改动欢迎、本地怎么自检、提 PR 的流程与编码约定。

## 先分清两种"共建"

- **代码 / 规范 / 文档共建（本仓库欢迎）**：校验脚本、记账与索引脚本、检索查重、库规范、接入协议、示例库结构与文档，都可以通过 fork → PR 参与改进。
- **多人共写同一份记忆库（当前不在设计内）**：这套库定位**单机单人**，没有权限体系、没有实时协同、也没有完整并发控制。多个贡献者并行编辑同一批条目仍会产生 Markdown 冲突，项目不提供多人同时写库的能力。详见 README「能力边界与运行假设」。

换句话说：你可以参与改进这套工具和规则，但不要把它当成一个多人实时协作的经验库来用。

## 可以贡献什么

| 类型 | 例子 | 同步要求 |
|---|---|---|
| 校验规则 | 在 `validate.ps1` 增加一条可机器判定的检查 | 同步 README 检查项表、`docs/库规范.md`；必要时补回归用例 |
| 记账 / 权重口径 | 调整归因、胜负、衰减相关逻辑 | 同步 `docs/账目一致性.md`、`docs/定级定星规则.md`，并在回归测试里覆盖 |
| 检索 / 查重 | 改进 `semantic-search.ps1` / `semantic-dupcheck.ps1` | 保持"只读增强、不改账、不计分"的边界；补 `test-search.ps1` 回归 |
| 文档 / 示例 | 修正表述、补示例条目、翻译 | 示例条目必须是脱敏的通用样例，**不得带入个人真实记忆、联系方式或隐私信息** |

不接受：把个人真实经验库、主人资料库内容提交到上游示例库；为追求"全自动"而去掉人工复核 / 人工定级环节。

## 本地环境

- 零依赖，只需 PowerShell：Windows PowerShell 5.1、PowerShell 7、Linux pwsh 7 均可。
- 脚本路径一律用 `Join-Path` 逐段拼接，不硬编码 `\` 或 `/`。
- 文本读写显式指定 UTF-8；`.md` 用 UTF-8 **无 BOM**。

### 编码硬约束（容易踩坑）

- **`.ps1` 脚本必须是 UTF-8 with BOM**：否则 Windows PowerShell 5.1 会把无 BOM 的 UTF-8 当中文系统 ANSI（GBK）读取，中文注释和字符串在解析阶段就崩，而 CI（PS 7）却是绿的——本机红 / CI 绿是最坏的分裂。
- `scripts/check-bom.ps1` 是这条约束的 CI 门禁，它自身用纯 ASCII 编写。
- 编辑器可参考仓库内 `.vscode/settings.json`（已把 `.ps1` 固定为 `utf8bom`）。

## 提交前本地自检（与 CI 等价）

CI（`.github/workflows/validate.yml`）在每次 push 和 PR 上跑下面这些步骤；提 PR 前请在本地全部跑通，退出码 `0`：

```powershell
# 1) .ps1 编码门禁
pwsh ./scripts/check-bom.ps1

# 2) 派生索引一致性（根库 + 示例库）
pwsh ./scripts/build-index.ps1 -Check
pwsh ./scripts/build-index.ps1 -Vault ./examples/示例库 -Check

# 3) 示例库 Strict 校验
pwsh ./scripts/validate.ps1 -Vault ./examples/示例库 -Strict

# 4) 账目回归：注入 6 类数字对不上的错误，断言校验器逐条抓住
pwsh ./scripts/test-accounting.ps1

# 5) 检索回归：粗筛命中、状态排除、派生权重取值按预期
pwsh ./scripts/test-search.ps1

# 6) 全新初始化一个临时库并 Strict 校验（跑完可删）
pwsh ./scripts/init.ps1 -Path ./ci-vault
pwsh ./scripts/validate.ps1 -Vault ./ci-vault -Strict
```

Windows PowerShell 5.1 若被执行策略拦住：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1 -Vault ./examples/示例库 -Strict
```

## 提交流程

1. Fork 本仓库，从 `main` 切出特性分支（如 `fix/dupcheck-threshold`、`docs/contributing`）。
2. 改动保持小而聚焦：一个 PR 只解决一类问题，便于评审和回滚。
3. 提交信息写清**动机 + 改动**；涉及口径变化的，在正文说明为什么这么改、影响哪些字段或状态。
4. 发起 PR，按 PR 模板勾选自检清单；关联对应的 Issue（如有）。
5. 等待 CI 全绿；main 分支的合入需经评审与 CI 通过，不直接向 main 推送。

## 改了口径别忘了同步文档

- 新增 / 修改校验项 → README「校验器检查什么」表 + `docs/库规范.md`
- 改动归因、胜负、衰减、定级 → `docs/账目一致性.md`、`docs/定级定星规则.md`
- 改动 Agent 读写流程 → `docs/AGENT_PROTOCOL.md`

## 行为准则

讨论就事论事，聚焦问题与方案；尊重不同背景的贡献者。维护者保留拒绝不符合项目定位（单机单人、人工复核兜底、本地零依赖）的改动的权利。
