#!/usr/bin/env pwsh
<#
.SYNOPSIS
    本地关键词召回：按查询词在经验库里找最匹配的 EXP 候选（只读，不改账）。

.DESCRIPTION
    作为索引扫描之外的第二路召回：默认走零依赖本地字面相似度（标题/标签/正文分段 bigram + 词集合 Jaccard），
    本质是关键词/字面匹配，不是向量语义理解，对纯近义表述覆盖有限；真向量 embedding 后端为可选预留。
    脚本只输出候选排序，不写库、不改计数与权重。

.PARAMETER Vault
    库根目录。默认取脚本所在目录的上一级。

.PARAMETER Query
    查询词（当前任务描述或想复用的场景）。

.PARAMETER TopK
    返回候选条数，默认 5。

.PARAMETER Grain
    可选，只返回指定颗粒度：tactic / rule / principle。

.EXAMPLE
    pwsh ./scripts/semantic-search.ps1 -Vault ./my-vault -Query "不熟的功能先调研再动手" -TopK 5
#>
[CmdletBinding()]
param(
    [string]$Vault,
    [Parameter(Mandatory = $true)][string]$Query,
    [int]$TopK = 5,
    [string]$Grain = ''
)

if ([string]::IsNullOrWhiteSpace($Vault)) {
    $Vault = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
}
$ErrorActionPreference = 'Stop'
$vault = (Resolve-Path -LiteralPath $Vault).Path

. (Join-Path $PSScriptRoot 'lib/Similarity.ps1')

$expDir = Join-Path $vault '10-经验库'
if (-not (Test-Path -LiteralPath $expDir)) { Write-Host "FAIL: 缺少 10-经验库 目录" -ForegroundColor Red; exit 1 }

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
        if ($lines[$i] -match '^([A-Za-z0-9_\-]+):\s*(.*)$') { $fm[$matches[1]] = $matches[2].Trim().Trim('"').Trim("'") }
    }
    return @{ Data = $fm; Lines = $lines }
}

# 抽取指定 ## 章节的正文，拼进可检索文本
function Get-SectionText {
    param([string[]]$Lines, [string]$Heading)
    $in = $false; $buf = New-Object System.Collections.Generic.List[string]
    foreach ($line in $Lines) {
        if ($line -match '^##\s') { $in = ($line -match [regex]::Escape($Heading)); continue }
        if ($in) { $buf.Add($line) }
    }
    return ($buf -join ' ')
}

$candidates = New-Object System.Collections.Generic.List[object]

Get-ChildItem -LiteralPath $expDir -Filter '*.md' -File -Recurse | ForEach-Object {
    if ($_.Name.StartsWith('_')) { return }
    $fm = Read-FrontMatter $_.FullName
    if ($null -eq $fm) { return }
    $d = $fm.Data
    if ($Grain -ne '' -and $d['grain'] -ne $Grain) { return }

    $docBody = ((Get-SectionText $fm.Lines '适用场景') + ' ' +
        (Get-SectionText $fm.Lines '做法') + ' ' +
        (Get-SectionText $fm.Lines '反例与失效条件') + ' ' + $d['aliases'])

    $score = Get-EntrySimilarity -QueryTitle $Query -QueryTags '' -QueryBody $Query `
        -DocTitle $d['title'] -DocTags $d['tags'] -DocBody $docBody

    $candidates.Add([pscustomobject]@{
        Id       = $d['id']
        Title    = $d['title']
        Grain    = $d['grain']
        Weight   = $d['weight']
        Status   = $d['status']
        Score    = $score
    })
}

$ranked = $candidates | Sort-Object Score -Descending | Select-Object -First $TopK

Write-Host "查询：$Query" -ForegroundColor Cyan
if ($ranked.Count -eq 0) { Write-Host "库内无候选条目。" -ForegroundColor Yellow; exit 0 }

$ranked | ForEach-Object {
    Write-Host ("{0,-9} {1,-6} L{2,-4} {3}  相似度 {4}" -f $_.Id, $_.Grain, $_.Weight, $_.Title, $_.Score)
}
Write-Host "`n提示：关键词召回只给候选排序；是否采用仍按协议 §2.2 做适用性过滤与权重裁决。" -ForegroundColor DarkGray
exit 0
