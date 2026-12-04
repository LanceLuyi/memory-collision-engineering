#!/usr/bin/env pwsh
<#
.SYNOPSIS
    一键初始化一个新的 Memory Collision Engineering 库。

.DESCRIPTION
    在指定目录生成完整的四层库骨架 + 模板 + 最小可用的示例条目，
    然后立刻跑一遍校验器，确认新库是 PASS 的。

.PARAMETER Path
    要创建的库目录。默认 ./my-vault

.PARAMETER Force
    目标目录已存在时仍继续（不会删除已有文件）。

.EXAMPLE
    pwsh ./scripts/init.ps1 -Path ./my-vault
#>
[CmdletBinding()]
param(
    [string]$Path = './my-vault',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
# 绝对路径直接用，相对路径才拼当前目录（Join-Path 遇到绝对路径会拼出非法路径）
if ([System.IO.Path]::IsPathRooted($Path)) {
    $target = $Path
} else {
    $target = Join-Path (Get-Location) $Path
}

# 跨平台路径拼接：不用硬编码反斜杠，逐段 Join-Path
function New-Dir {
    param([string[]]$Parts)
    $p = $target
    foreach ($part in $Parts) { $p = Join-Path $p $part }
    New-Item -ItemType Directory -Path $p -Force | Out-Null
    return $p
}

# 跨平台文件路径
function Get-Path {
    param([string[]]$Parts)
    $p = $target
    foreach ($part in $Parts) { $p = Join-Path $p $part }
    return $p
}

# 统一写文件为 UTF-8 无 BOM：
#   PS 5.1 的 -Encoding UTF8 会写 BOM，PS 7 默认 UTF8 无 BOM，两边行为不一致，
#   而校验器的 frontmatter 解析依赖首行严格等于 '---'，BOM 会导致匹配失败。
. (Join-Path $PSScriptRoot 'lib\Atomic.ps1')
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Write-VaultFile {
    param([string]$Path, [string]$Content)
    Write-AtomicFile -Path $Path -Content $Content -Encoding $Utf8NoBom
}

if (Test-Path -LiteralPath $target) {
    if (-not $Force) {
        Write-Host "目标目录已存在：$target" -ForegroundColor Red
        Write-Host "加 -Force 继续（不会覆盖已有文件）。" -ForegroundColor Yellow
        exit 1
    }
    Write-Host "目标已存在，使用 -Force 继续。" -ForegroundColor Yellow
} else {
    New-Item -ItemType Directory -Path $target -Force | Out-Null
}

$dirs = @(
    @('10-经验库','99-待废弃'),
    @('10-经验库','碰撞记录'),
    @('20-主人资料库'),
    @('30-记忆库','每日'),
    @('30-记忆库','复盘'),
    @('30-记忆库','里程碑'),
    @('90-判断'),
    @('.dsh','模板')
)
foreach ($d in $dirs) { New-Dir -Parts $d | Out-Null }

$today = Get-Date -Format 'yyyy-MM-dd'
$validUntil = (Get-Date).AddDays(30).ToString('yyyy-MM-dd')
$expId = 'EXP-0001'

# ---- 经验条目 ----
$exp = @"
---
id: $expId
type: 经验
title: 把这里换成你的第一条经验标题
grain: tactic
importance: 待评级
weight: 0
status: 待评级
graded_by: 默认
graded_at: $today
confidence: 单次有效
uses: 0
wins: 0
losses: 0
created: $today
updated: $today
last_used: $today
last_validated: $today
valid_until: $validUntil
tags: []
source: 第一次使用
aliases: [$expId]
---

# $expId｜把这里换成你的第一条经验标题

> 一句话说明：什么情况下用这条经验，做法是什么。

## 适用场景
- 触发条件：
- 不适用：

## 前提条件
- 适用环境 / 前提（工具版本、对象类型、约束）：

## 做法
1. ...

## 预期结果
- 按这条做法，期望达到什么效果。

## 实际结果
- 尚未复现，待首次使用后回填。

## 反例与失效条件
- 什么情况下这条经验会失灵；出现哪些信号就不要再套用。
- （`grain: tactic` 时此项可留空；`rule` / `principle` 必填）

## 证据
- 来源任务：[[S-$today]]
- 结果：

## 使用记录
| 日期 | 场景 | 命中方式 | 星级 | 归因 | 权重变化 | 结果 |
|---|---|---|---|---|---|---|
<!-- 事件行：{{use 日期 | 星级 | 归因 | 命中方式 | 记录者(可选)}} -->

## 关联
- [[X-001]]
"@
Write-VaultFile -Path (Get-Path @('10-经验库', "$expId-示例经验.md")) -Content $exp

# ---- 主人资料 ----
$x = @"
---
id: X-001
type: 主人资料
title: 协作规则与偏好
created: $today
updated: $today
tags: [协作]
source: 初始化模板
aliases: [X-001]
---

# X-001｜协作规则与偏好

X｜这里写你希望 AI 长期记住的协作规则。每条区分【事实】（明确指令）与【推断】（AI 归纳，待确认）。

## 沟通
- 【事实】：

## 关联
- [[$expId]]
"@
Write-VaultFile -Path (Get-Path @('20-主人资料库', 'X-001-协作规则与偏好.md')) -Content $x

# ---- 每日记忆 ----
$s = @"
---
id: S-$today
type: 记忆
kind: 每日
date: $today
tags: []
---

# S-$today｜每日记忆

## 今日任务
- 

## 交付与结论
- 

## 决策与理由
- 

## 经验候选
- 无。

## 未闭环
- 暂无。| 有效期至 $((Get-Date).AddDays(7).ToString('yyyy-MM-dd')) | 到期动作：关闭
"@
Write-VaultFile -Path (Get-Path @('30-记忆库', '每日', "S-$today.md")) -Content $s

# ---- Standing Answer ----
$sa = @"
---
id: SA-项目现状
type: 主人资料
title: 项目现状 Standing Answer
created: $today
updated: $today
---

# SA｜项目现状

> 长期有效的答案页。内容全部双链指回 EXP/X/S，自身不产生新事实。

## 现在在做什么
- 

## 下一步
1. 

## 变更记录
| 日期 | 动作 | 改了什么 | 依据 |
|---|---|---|---|
| $today | 新增 | 首版 | [[X-001]] |
"@
Write-VaultFile -Path (Get-Path @('90-判断', 'SA-项目现状.md')) -Content $sa

# ---- 索引与碰撞台账 ----
$index = @"
# 经验索引

<!-- GENERATED: 本文件由 scripts/build-index.ps1 自动生成，请勿手改；新增或改动条目后重跑该脚本重建。 -->

> 一屏看完全部经验。开局先扫这里，命中才读全文。

## 一览

| 编号 | 颗粒度 | 什么时候用（触发） | 一句话做法 | 别用的时候 | 权重 | 状态 | 置信度 | 出过几次力 |
|---|---|---|---|---|---|---|---|---|
| $expId | tactic |  |  |  | L0 | 待评级 | 单次有效 | 0 次 |

## 已归档

（空）
"@
Write-VaultFile -Path (Get-Path @('10-经验库', '_索引.md')) -Content $index

$collide = @"
# 碰撞记录 · $today

> 两条经验对同一决策给出不同做法时，在这里留一行，并在回复中当场展示给主人。
> 按日分片：`碰撞记录/YYYY-MM-DD.md`，与每日记忆同构，追加型改动不易冲突。

| 日期 | 经验 A | 权重 A | 经验 B | 权重 B | 采用 | 理由 | 执行结果 | 复盘结论 |
|---|---|---|---|---|---|---|---|---|
"@
Write-VaultFile -Path (Get-Path @('10-经验库', '碰撞记录', "$today.md")) -Content $collide

# ---- 模板 ----
$tpl = @"
---
id: EXP-XXXX
type: 经验
title: 
grain: tactic
importance: 待评级
weight: 0
status: 待评级
graded_by: 默认
graded_at: YYYY-MM-DD
confidence: 单次有效
uses: 0
wins: 0
losses: 0
created: YYYY-MM-DD
updated: YYYY-MM-DD
last_used: YYYY-MM-DD
last_validated: YYYY-MM-DD
valid_until: YYYY-MM-DD
tags: []
source: 
aliases: [EXP-XXXX]
---

# EXP-XXXX｜

> 一句话说明：什么情况下用这条经验，做法是什么。

## 适用场景
- 触发条件：
- 不适用：

## 前提条件
- 适用环境 / 前提（工具版本、对象类型、约束）：

## 做法
1. ...

## 预期结果
- 按这条做法，期望达到什么效果。

## 实际结果
- 落地后真实结果如何；与预期的偏差在哪。

## 反例与失效条件
- 什么情况下这条经验会失灵；出现哪些信号就不要再套用。
- （`grain: tactic` 时此项可留空；`rule` / `principle` 必填）

## 证据
- 来源任务：[[S-YYYY-MM-DD]]
- 结果：

## 使用记录
| 日期 | 场景 | 命中方式 | 星级 | 归因 | 权重变化 | 结果 |
|---|---|---|---|---|---|---|

<!-- 事件行（权威计数记录）：{{use 日期 | 星级 | 归因 | 命中方式 | 记录者(可选)}}；计数与权重由事件行累加，build-index 重算回填。 -->

## 关联
- [[EXP-0001]]
"@
Write-VaultFile -Path (Get-Path @('.dsh', '模板', 'EXP-模板.md')) -Content $tpl

Write-Host "已创建：$target" -ForegroundColor Green

# ---- 立刻自检 ----
$validator = Join-Path $PSScriptRoot 'validate.ps1'
if (Test-Path -LiteralPath $validator) {
    Write-Host "`n--- 自检 ---" -ForegroundColor Cyan
    & $validator -Vault $target
    exit $LASTEXITCODE
}
