#!/usr/bin/env pwsh
<#
.SYNOPSIS
    经验使用记账脚本 —— 回填使用记录与 frontmatter 计数权重。

.DESCRIPTION
    Agent 只需给出命中方式、星级、归因，计数与权重由脚本按 docs/定级定星规则.md §四 计算，
    并写回条目文件。_索引.md 是派生物，记账后由 build-index.ps1 重建，本脚本不再改索引。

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
    [string]$Result = '',
    [string]$By = ''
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

. (Join-Path $PSScriptRoot 'lib\Atomic.ps1')

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Read-TextFile { param([string]$Path) return [System.IO.File]::ReadAllText($Path, $Utf8NoBom) }
# 写入走临时文件 + 原子替换，避免截断重写时读到半截文件。
function Write-TextFile { param([string]$Path, [string]$Content) Write-AtomicFile -Path $Path -Content $Content -Encoding $Utf8NoBom }

# 乐观锁指纹：写前快照，写回前比对；期间文件被改动则中止，避免覆盖他人写入。
function Get-FileFingerprint {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $hash = $sha.ComputeHash($bytes)
    return [BitConverter]::ToString($hash) -replace '-', ''
}

# ---- 定位条目文件 ----
$expDir = Join-Path $vault '10-经验库'
if (-not (Test-Path -LiteralPath $expDir)) { Write-Host "FAIL: 缺少 10-经验库 目录" -ForegroundColor Red; exit 1 }
$entry = Get-ChildItem -LiteralPath $expDir -Filter '*.md' -File -Recurse |
    Where-Object { $_.BaseName -like "$Id-*" } | Select-Object -First 1
if ($null -eq $entry) { Write-Host "FAIL: 找不到条目 $Id" -ForegroundColor Red; exit 1 }

$lines = @((Read-TextFile -Path $entry.FullName) -split "`r?`n")
if ($lines.Count -lt 3 -or $lines[0].Trim() -ne '---') { Write-Host "FAIL: $Id 缺少 frontmatter" -ForegroundColor Red; exit 1 }

# 乐观锁：读取后记录指纹，写回前若文件被并发改动则中止，不覆盖。
$beforeHash = Get-FileFingerprint -Path $entry.FullName

# 解析 frontmatter
$fmEnd = -1
for ($i = 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq '---') { $fmEnd = $i; break } }
if ($fmEnd -lt 0) { Write-Host "FAIL: $Id frontmatter 未闭合" -ForegroundColor Red; exit 1 }

$fm = @{}
for ($i = 1; $i -lt $fmEnd; $i++) {
    if ($lines[$i] -match '^([A-Za-z0-9_\-]+):\s*(.*)$') { $fm[$matches[1]] = $matches[2].Trim().Trim('"').Trim("'") }
}
# 计数与权重由事件行累加、build-index.ps1 重算回填；
# 本脚本只追加一条事件行（权威审计记录），并更新使用时间，不自算权重。
$today = Get-Date -Format 'yyyy-MM-dd'

function Set-FmField {
    param([string[]]$Lines, [string]$Key, [string]$Value, [int]$End)
    for ($i = 1; $i -lt $End; $i++) {
        if ($Lines[$i] -match "^$([regex]::Escape($Key)):\s*") { $Lines[$i] = "$Key`: $Value"; return $Lines }
    }
    return $Lines
}
$lines = Set-FmField $lines 'last_used'    $today $fmEnd
$lines = Set-FmField $lines 'updated'      $today $fmEnd

# 事件行：{{use 日期 | 星级 | 归因 | 命中方式 | 记录者(可选)}}
$byPart = if ($By) { " | $By" } else { '' }
$eventRow = "{{use $today | ★$Star | $Attribution | $Hit$byPart}}"

# 人读表格行（兼容视图，权威计数以事件行为准）
$recordRow = "| $today | $Scene | $Hit | $Star | $Attribution | — | $Result |"

$recordHead = -1
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^##\s*使用记录') { $recordHead = $i; break } }
if ($recordHead -ge 0) {
    # 插到使用记录段末尾（下一个 ## 标题之前）
    $insertAt = $lines.Count
    for ($i = $recordHead + 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^##\s') { $insertAt = $i; break }
    }
    $lines = $lines[0..($insertAt - 1)] + $recordRow + $eventRow + $lines[$insertAt..($lines.Count - 1)]
} else {
    $lines += '', '## 使用记录', '| 日期 | 场景 | 命中方式 | 星级 | 归因 | 权重变化 | 结果 |', '|---|---|---|---|---|---|---|', $recordRow, $eventRow
}

# 乐观锁比对：读取后若条目被并发修改，指纹不一致 → 中止，不覆盖。
$afterHash = Get-FileFingerprint -Path $entry.FullName
if ($afterHash -ne $beforeHash) {
    Write-Host "FAIL: $Id 在记账期间被并发修改，请重读后重试（乐观锁中止）" -ForegroundColor Red
    exit 1
}

Write-TextFile -Path $entry.FullName -Content ($lines -join "`r`n")

# 注：_索引.md 是派生物，记账后由 build-index.ps1 重建，本脚本不再回填索引行。

# ---- 摘要 ----
Write-Host "记账完成：$Id" -ForegroundColor Green
Write-Host "  归因=$Attribution  命中=$Hit  星级=$Star"
Write-Host "  提示：计数与权重由事件行累加，跑 build-index.ps1 重算回填；importance / status / confidence 未改动。"
Write-Host "  提示：索引由 build-index.ps1 重建；提交前跑 build-index.ps1 -Check。" -ForegroundColor DarkGray
exit 0
