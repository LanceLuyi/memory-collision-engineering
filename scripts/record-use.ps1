#!/usr/bin/env pwsh
<#
.SYNOPSIS
    经验使用记账脚本 —— 一次调用自动完成「使用记录 + frontmatter + 索引」三处同步。

.DESCRIPTION
    把原本要手工走的「表 → 头 → 变 → 索」四步收进脚本：Agent 只需给出命中方式、星级、归因，
    计数与权重由脚本按 docs/定级定星规则.md §四 计算，并同步条目文件与 _索引.md 镜像行。

    脚本只动使用计分，不改动 importance / status / confidence ——
    定级、晋升、置信度升级仍需人工复核，不属于机械回填范围。

.PARAMETER Vault
    库根目录。默认取脚本所在目录的上一级（即仓库根）。

.PARAMETER Id
    经验编号，如 EXP-0001。

.PARAMETER Star
    本次效果 1–5 星；未评记 —（默认）。

.PARAMETER Attribution
    归因：方法有效 / 执行偏差 / 情境不匹配 / 外部因素 / 未评级（默认 未评级）。

.PARAMETER Hit
    命中方式：采用 / 参考 / 不适用（默认 采用）。

.PARAMETER Scene
    本次场景一句话（写入使用记录）。

.PARAMETER Result
    本次结果一句话（写入使用记录）。

.EXAMPLE
    pwsh ./scripts/record-use.ps1 -Vault ./my-vault -Id EXP-0001 -Star 4 -Attribution 方法有效 -Hit 采用 -Scene "技术选型"
#>
[CmdletBinding()]
param(
    [string]$Vault,
    [Parameter(Mandatory = $true)][string]$Id,
    [string]$Star = '—',
    [string]$Attribution = '未评级',
    [string]$Hit = '采用',
    [string]$Scene = '',
    [string]$Result = ''
)

# 注意：不要写成 param([string]$Vault = (Split-Path -Parent $PSScriptRoot))。
# PowerShell 5.1 在求值 param 默认值时 $PSScriptRoot 尚未绑定，会得到空字符串。
if ([string]::IsNullOrWhiteSpace($Vault)) {
    $Vault = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
}

$ErrorActionPreference = 'Stop'
$vault = (Resolve-Path -LiteralPath $Vault).Path

$ValidAttribution = @('方法有效', '执行偏差', '情境不匹配', '外部因素', '未评级')
$ValidHit         = @('采用', '参考', '不适用')

# ---- 入参校验 ----
if ($Attribution -notin $ValidAttribution) {
    Write-Host "FAIL: 归因非法（$Attribution），允许 $($ValidAttribution -join '/')" -ForegroundColor Red
    exit 1
}
if ($Hit -notin $ValidHit) {
    Write-Host "FAIL: 命中方式非法（$Hit），允许 $($ValidHit -join '/')" -ForegroundColor Red
    exit 1
}
if ($Star -ne '—' -and $Star -notmatch '^[1-5]$') {
    Write-Host "FAIL: 星级非法（$Star），允许 1–5 或 —" -ForegroundColor Red
    exit 1
}

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Read-TextFile { param([string]$Path) return [System.IO.File]::ReadAllText($Path, $Utf8NoBom) }
function Write-TextFile { param([string]$Path, [string]$Content) [System.IO.File]::WriteAllText($Path, $Content, $Utf8NoBom) }

# ---- 定位条目文件 ----
$expDir = Join-Path $vault '10-经验库'
if (-not (Test-Path -LiteralPath $expDir)) { Write-Host "FAIL: 缺少 10-经验库 目录" -ForegroundColor Red; exit 1 }
$entry = Get-ChildItem -LiteralPath $expDir -Filter '*.md' -File -Recurse |
    Where-Object { $_.BaseName -like "$Id-*" } | Select-Object -First 1
if ($null -eq $entry) { Write-Host "FAIL: 找不到条目 $Id" -ForegroundColor Red; exit 1 }

$lines = @((Read-TextFile -Path $entry.FullName) -split "`r?`n")
if ($lines.Count -lt 3 -or $lines[0].Trim() -ne '---') { Write-Host "FAIL: $Id 缺少 frontmatter" -ForegroundColor Red; exit 1 }

# 解析 frontmatter
$fmEnd = -1
for ($i = 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq '---') { $fmEnd = $i; break } }
if ($fmEnd -lt 0) { Write-Host "FAIL: $Id frontmatter 未闭合" -ForegroundColor Red; exit 1 }

$fm = @{}
for ($i = 1; $i -lt $fmEnd; $i++) {
    if ($lines[$i] -match '^([A-Za-z0-9_\-]+):\s*(.*)$') { $fm[$matches[1]] = $matches[2].Trim().Trim('"').Trim("'") }
}
foreach ($k in 'uses','wins','losses','weight') {
    if (-not $fm.ContainsKey($k) -or $fm[$k] -notmatch '^\d+$') { Write-Host "FAIL: $Id 字段 $k 缺失或非整数，先手工补齐" -ForegroundColor Red; exit 1 }
}

# ---- 计分（规则见 docs/定级定星规则.md §四）----
$today = Get-Date -Format 'yyyy-MM-dd'
$uses  = [int]$fm['uses']  + 1
$wins  = [int]$fm['wins']
$losses = [int]$fm['losses']
$weight = [int]$fm['weight']
$delta = 0
$deltaText = '—'

# 时间衰减（见 docs/定级定星规则.md §六）：
# 距上次使用超过 90 天，存量权重先 ×0.9 再累加本次星级；衰减只动权重，不计胜负。
$decayNote = ''
$lastUsedRaw = $fm['last_used']
if ($lastUsedRaw -match '^\d{4}-\d{2}-\d{2}$') {
    $lu = [datetime]::ParseExact($lastUsedRaw, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $idleDays = (Get-Date).Date.Subtract($lu).TotalDays
    if ($idleDays -gt 90) {
        $weight = [Math]::Max(0, [int][Math]::Floor($weight * 0.9))
        $decayNote = "距上次使用 $([int]$idleDays) 天，存量权重已先衰减 ×0.9"
    }
}

if ($Attribution -eq '方法有效' -and $Star -match '^[1-5]$') {
    $starNum = [int]$Star
    if ($starNum -ge 3) { $wins++; $delta = $starNum }
    else { $losses++; $delta = -$starNum }
    $weight = [Math]::Max(0, $weight + $delta)
    $deltaText = if ($delta -ge 0) { "+$delta" } else { "$delta" }
}
# 其余归因（执行偏差/情境不匹配/外部因素/未评级）：只记 uses，不动胜负与权重。

# ---- 回写 frontmatter 字段 ----
function Set-FmField {
    param([string[]]$Lines, [string]$Key, [string]$Value, [int]$End)
    for ($i = 1; $i -lt $End; $i++) {
        if ($Lines[$i] -match "^$([regex]::Escape($Key)):\s*") { $Lines[$i] = "$Key`: $Value"; return $Lines }
    }
    return $Lines
}
$lines = Set-FmField $lines 'uses'        $uses       $fmEnd
$lines = Set-FmField $lines 'wins'        $wins       $fmEnd
$lines = Set-FmField $lines 'losses'      $losses     $fmEnd
$lines = Set-FmField $lines 'weight'      $weight     $fmEnd
$lines = Set-FmField $lines 'last_used'    $today      $fmEnd
$lines = Set-FmField $lines 'updated'      $today      $fmEnd

# ---- 追加使用记录行 ----
$recordRow = "| $today | $Scene | $Hit | $Star | $Attribution | $deltaText | $Result |"
$recordHead = -1
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^##\s*使用记录') { $recordHead = $i; break } }
if ($recordHead -ge 0) {
    # 找到表头后的分隔行（|---|...|），插在它后面
    $sep = -1
    for ($i = $recordHead + 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -match '^\|[\s\-:\|]+\|$') { $sep = $i; break }
        if ($lines[$i] -match '^##\s') { break }
    }
    if ($sep -ge 0) { $lines = $lines[0..$sep] + $recordRow + $lines[($sep + 1)..($lines.Count - 1)] }
    else { $lines += $recordRow }
} else {
    $lines += '', '## 使用记录', '| 日期 | 场景 | 命中方式 | 星级 | 归因 | 权重变化 | 结果 |', '|---|---|---|---|---|---|---|', $recordRow
}

Write-TextFile -Path $entry.FullName -Content ($lines -join "`r`n")

# ---- 同步 _索引.md 镜像行 ----
$indexPath = Join-Path $expDir '_索引.md'
if (Test-Path -LiteralPath $indexPath) {
    $indexLines = @((Read-TextFile -Path $indexPath) -split "`r?`n")
    for ($i = 0; $i -lt $indexLines.Count; $i++) {
        $t = $indexLines[$i].Trim()
        if (-not $t.StartsWith('|')) { continue }
        if ($t -notmatch [regex]::Escape($Id)) { continue }

        $cells = @($t.Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
        for ($c = 0; $c -lt $cells.Count; $c++) {
            # 权重列：保留原有 (默认) 标记
            if ($cells[$c] -match '^L(\d+)(\(默认\))?$') {
                $mark = if ($matches[2]) { '(默认)' } else { '' }
                $cells[$c] = "L$weight$mark"
            }
            # 次数列：N 次（M 胜 K 负）
            if ($cells[$c] -match '^\d+\s*次') {
                $cells[$c] = "$uses 次（$wins 胜 $losses 负）"
            }
        }
        $indexLines[$i] = '| ' + ($cells -join ' | ') + ' |'
    }
    Write-TextFile -Path $indexPath -Content ($indexLines -join "`r`n")
}

# ---- 摘要 ----
Write-Host "记账完成：$Id" -ForegroundColor Green
Write-Host "  uses=$uses  wins=$wins  losses=$losses  weight=$weight（$deltaText）"
Write-Host "  归因=$Attribution  命中=$Hit  星级=$Star"
if ($decayNote) { Write-Host "  衰减：$decayNote" -ForegroundColor Yellow }
Write-Host "  提示：importance / status / confidence 未改动，晋升与定级仍需人工复核。"
exit 0
