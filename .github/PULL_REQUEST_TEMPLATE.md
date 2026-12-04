## 改动说明

这个 PR 解决什么问题、动机是什么；口径变化请说明旧口径如何过渡。

## 改动类型

- [ ] 校验规则（`validate.ps1` / 校验项）
- [ ] 记账 / 权重 / 衰减口径
- [ ] 检索 / 查重
- [ ] 初始化 / 钩子 / 工程化
- [ ] 文档 / 规范 / 示例
- [ ] 回归测试

## 自检清单

- [ ] 本地已跑通与 CI 等价的自检：`check-bom.ps1`、`build-index.ps1 -Check`（根库 + 示例库）、`validate.ps1 -Strict`、`test-accounting.ps1`、`test-search.ps1`、init 临时库校验，退出码均为 0
- [ ] 新增 / 修改的 `.ps1` 为 UTF-8 with BOM；`.md` 为 UTF-8 无 BOM；路径用 `Join-Path`
- [ ] 跨 PowerShell 5.1 / 7 与 Linux pwsh 均可运行（如涉及脚本逻辑）
- [ ] 口径变化已同步对应文档：README 检查项表、`docs/库规范.md`、`docs/账目一致性.md`、`docs/定级定星规则.md`、`docs/AGENT_PROTOCOL.md`（按改动范围）
- [ ] 示例库条目为脱敏通用样例，未带入个人真实记忆、联系方式或隐私信息

## 关联 Issue

Closes #（如有）

## 回归说明

新增 / 改动行为如何被验证：注入了什么错误、校验器是否抓住、检索 / 查重命中是否符合预期。
