#!/usr/bin/env pwsh
<#
.SYNOPSIS
    从经验条目重建 _索引.md（索引为唯一派生视图，勿手改）。

.DESCRIPTION
    _索引.md 不由人工维护：本脚本扫描 10-经验库/ 下全部 EXP 条目，定级/状态/
    颗粒度/置信度取 frontmatter，计数与权重从事件行纯函数重算，生成索引表。

    写者边界：本脚本只读条目文件，唯一写目标是 _索引.md；计数/权重/最近使用
    等派生值不回写条目 frontmatter，条目只留事件行这一份权威记录。

    - 不带 -Check：直接写回 _索引.md（原子替换）。
    - 带 -Check  ：只把生成结果与仓库内现有索引比对，不一致则退出码 1 并提示重建，
                    供 pre-commit 门禁与 CI 使用。

.PARAMETER Vault
    库根目录。默认取脚本所在目录的上一级。

.PARAMETER Check
    只校验现有索引是否与生成结果一致，不写文件。

.EXAMPLE
    pwsh ./scripts/build-index.ps1
    pwsh ./scripts/build-index.ps1 -Check
#>
[CmdletBinding()]
param(
    [string]$Vault,
    [switch]$Check
)

if ([string]::IsNullOrWhiteSpace($Vault)) {
    $Vault = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
}

$ErrorActionPreference = 'Stop'
$vault = (Resolve-Path -LiteralPath $Vault).Path

. (Join-Path $PSScriptRoot 'lib\Atomic.ps1')
. (Join-Path $PSScriptRoot 'lib\Recount.ps1')

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Read-TextFile { param([string]$Path) return [System.IO.File]::ReadAllText($Path, $Utf8NoBom) }

function Read-FrontMatter {
    param([string]$Path)
    $lines = @((Read-TextFile -Path $Path) -split "`r?`n")
    if ($lines.Count -lt 3 -or $lines[0].Trim() -ne '---') { return $null }
    $end = -1
    for ($i = 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq '---') { $end = $i; break } }
    if ($end -lt 0) { return $null }
    $fm = @{}
    for ($i = 1; $i -lt $end; $i++) {
        $line = $lines[$i]
        if ($line.Trim() -eq '' -or $line -match '^\s*#') { continue }
        if ($line -match '^([A-Za-z0-9_\-]+):\s*(.*)$') { $fm[$matches[1]] = $matches[2].Trim().Trim('"').Trim("'") }
    }
    return @{ Data = $fm; Lines = $lines; EndLine = $end }
}

# 取某个正文段落的第一条非空内容，去掉列表符与表格行，作为索引摘要。
function Get-SectionFirst {
    param([string]$Body, [string]$Heading)
    $lines = $Body -split "`r?`n"
    $in = $false
    foreach ($l in $lines) {
        if ($l -match "^##\s*$([regex]::Escape($Heading))") { $in = $true; continue }
        if ($in -and $l -match '^##\s') { break }
        if ($in) {
            $t = $l.Trim()
            if ($t -eq '' -or $t -match '^\|' -or $t -match '^#') { continue }
            return ($t -replace '^[-*]\s*', '')
        }
    }
    return ''
}

function Escape-Cell {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    return ($Text -replace '\|', '\|')
}

# 收集条目：按生命周期状态分三桶。
#   活跃  = active / 已验证，进主表，开局先扫；
#   候选  = 待评级，折叠在后，未确认前不进主表；
#   归档  = 待废弃 / 已归档，默认不扫，仅复盘与淘汰时查阅。
$expDir = Join-Path $vault '10-经验库'
$active    = New-Object System.Collections.Generic.List[object]
$candidate = New-Object System.Collections.Generic.List[object]
$archived  = New-Object System.Collections.Generic.List[object]

if (Test-Path -LiteralPath $expDir) {
    Get-ChildItem -LiteralPath $expDir -Filter '*.md' -File -Recurse | ForEach-Object {
        if ($_.Name.StartsWith('_')) { return }
        if ($_.FullName -match '[\\/]碰撞记录[\\/]') { return }
        $fm = Read-FrontMatter $_.FullName
        if ($null -eq $fm) { return }
        $d = $fm.Data
        $body = Read-TextFile -Path $_.FullName

        # 事件行为权威源：重算计数与权重（纯函数，不回写条目文件）。
        $rec = Get-EntryRecount -Body $body -Importance $d['importance']

        $grain   = $d['grain']
        $trigger = Escape-Cell (Get-SectionFirst $body '适用场景')
        $how     = Escape-Cell (Get-SectionFirst $body '做法')
        $avoid   = Escape-Cell (Get-SectionFirst $body '反例与失效条件')
        $gradedMark = if ($d['graded_by'] -eq '默认' -and $d['importance'] -ne '待评级') { '(默认)' } else { '' }

        $row = [pscustomobject]@{
            Id = $d['id']; Grain = $grain; Trigger = $trigger; How = $how; Avoid = $avoid
            Weight = $rec.Weight; Status = $d['status']; Confidence = $d['confidence']
            Uses = $rec.Uses; Wins = $rec.Wins; Losses = $rec.Losses; GradedMark = $gradedMark
        }
        switch ($d['status']) {
            'active'  { $active.Add($row) }
            '已验证'   { $active.Add($row) }
            '待评级'   { $candidate.Add($row) }
            '待废弃'   { $archived.Add($row) }
            '已归档'   { $archived.Add($row) }
            default   { $candidate.Add($row) }
        }
    }
}

function Format-IndexRows {
    param($List)
    $sb = New-Object System.Text.StringBuilder
    foreach ($r in ($List | Sort-Object Id)) {
        [void]$sb.AppendLine("| $($r.Id) | $($r.Grain) | $($r.Trigger) | $($r.How) | $($r.Avoid) | L$($r.Weight)$($r.GradedMark) | $($r.Status) | $($r.Confidence) | $($r.Uses) 次（$($r.Wins) 胜 $($r.Losses) 负） |")
    }
    return $sb.ToString().TrimEnd()
}

$tableHeader = @"
| 编号 | 颗粒度 | 什么时候用（触发） | 一句话做法 | 别用的时候 | 权重 | 状态 | 置信度 | 出过几次力 |
|---|---|---|---|---|---|---|---|---|
"@

$generated = @"
# 经验索引

<!-- GENERATED: 本文件由 scripts/build-index.ps1 自动生成，请勿手改；新增或改动条目后重跑该脚本重建。 -->

> 开局先扫「活跃经验」，命中才读全文；候选与归档折叠在后，默认不扫。

## 活跃经验

$tableHeader
$(Format-IndexRows $active)

## 候选（待评级）

$(if ($candidate.Count -gt 0) { $tableHeader + "`n" + (Format-IndexRows $candidate) } else { '（空）' })

## 已归档

$(if ($archived.Count -gt 0) { $tableHeader + "`n" + (Format-IndexRows $archived) } else { '（空）' })
"@

$indexPath = Join-Path $expDir '_索引.md'

if ($Check) {
    if (-not (Test-Path -LiteralPath $indexPath)) {
        Write-Host "FAIL: _索引.md 不存在，请先运行 build-index.ps1 生成" -ForegroundColor Red
        exit 1
    }
    $existing = (Read-TextFile -Path $indexPath) -replace "`r`n", "`n"
    $expected = $generated -replace "`r`n", "`n"
    if ($existing.TrimEnd() -ne $expected.TrimEnd()) {
        Write-Host "FAIL: _索引.md 与生成结果不一致（条目改动后需重建索引）" -ForegroundColor Red
        Write-Host "  修复：pwsh ./scripts/build-index.ps1" -ForegroundColor Yellow
        exit 1
    }
    Write-Host "PASS: _索引.md 与生成结果一致" -ForegroundColor Green
    exit 0
}

Write-AtomicFile -Path $indexPath -Content $generated
Write-Host "已重建：$indexPath" -ForegroundColor Green
exit 0
