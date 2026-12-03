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
    '10-经验库\99-待废弃',
    '20-主人资料库',
    '30-记忆库\每日',
    '30-记忆库\复盘',
    '30-记忆库\里程碑',
    '90-判断',
    '.dsh\模板'
)
foreach ($d in $dirs) {
    New-Item -ItemType Directory -Path (Join-Path $target $d) -Force | Out-Null
}

$today = Get-Date -Format 'yyyy-MM-dd'
$expId = 'EXP-0001'

# ---- 经验条目 ----
$exp = @"
---
id: $expId
type: 经验
title: 把这里换成你的第一条经验标题
importance: 待评级
weight: 0
status: 待评级
uses: 0
wins: 0
losses: 0
created: $today
updated: $today
tags: []
source: 第一次使用
aliases: [$expId]
---

# $expId｜把这里换成你的第一条经验标题

> 一句话说明：什么情况下用这条经验，做法是什么。

## 适用场景
- 触发条件：
- 不适用：

## 做法
1. ...

## 证据
- 来源任务：

## 使用记录
| 日期 | 场景 | 星级 | 权重变化 | 结果 |
|---|---|---|---|---|
"@
Set-Content -LiteralPath (Join-Path $target "10-经验库\$expId-示例经验.md") -Value $exp -Encoding UTF8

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
Set-Content -LiteralPath (Join-Path $target '20-主人资料库\X-001-协作规则与偏好.md') -Value $x -Encoding UTF8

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
Set-Content -LiteralPath (Join-Path $target "30-记忆库\每日\S-$today.md") -Value $s -Encoding UTF8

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
Set-Content -LiteralPath (Join-Path $target '90-判断\SA-项目现状.md') -Value $sa -Encoding UTF8

# ---- 索引与碰撞台账 ----
$index = @"
# 经验索引

> 一屏看完全部经验。开局先扫这里，命中才读全文。

## 一览

| 编号 | 什么时候用（触发） | 一句话做法 | 别用的时候 | 权重 | 状态 | 出过几次力 |
|---|---|---|---|---|---|---|
| $expId |  |  |  | L0 | 待评级 | 0 次 |

## 索引维护规则

1. 新增经验：先建 \`EXP-\` 文件，再在本表加一行。
2. 权重变化：同步改「权重」列（\`L\` + 数字），与文件 frontmatter 保持一致。
3. 状态变化：转「待废弃」的移到末尾「已归档」区。
"@
Set-Content -LiteralPath (Join-Path $target '10-经验库\_索引.md') -Value $index -Encoding UTF8

$collide = @"
# 碰撞记录

> 两条经验对同一决策给出不同做法时，在这里留一行，并在回复中当场展示给主人。

| 日期 | 经验 A | 权重 A | 经验 B | 权重 B | 采用 | 理由 | 执行结果 |
|---|---|---|---|---|---|---|---|
"@
Set-Content -LiteralPath (Join-Path $target '10-经验库\_碰撞记录.md') -Value $collide -Encoding UTF8

# ---- 模板 ----
$tpl = @"
---
id: EXP-XXXX
type: 经验
title: 
importance: 待评级
weight: 0
status: 待评级
uses: 0
wins: 0
losses: 0
created: YYYY-MM-DD
updated: YYYY-MM-DD
last_used: YYYY-MM-DD
tags: []
source: 
aliases: [EXP-XXXX]
---

# EXP-XXXX｜

> 一句话说明。

## 适用场景
- 触发：
- 不适用：

## 做法

## 证据

## 使用记录
| 日期 | 场景 | 星级 | 权重变化 | 结果 |
|---|---|---|---|---|
"@
Set-Content -LiteralPath (Join-Path $target '.dsh\模板\EXP-模板.md') -Value $tpl -Encoding UTF8

Write-Host "已创建：$target" -ForegroundColor Green

# ---- 立刻自检 ----
$validator = Join-Path $PSScriptRoot 'validate.ps1'
if (Test-Path -LiteralPath $validator) {
    Write-Host "`n--- 自检 ---" -ForegroundColor Cyan
    & $validator -Vault $target
    exit $LASTEXITCODE
}
