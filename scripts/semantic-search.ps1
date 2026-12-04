#!/usr/bin/env pwsh
<#
.SYNOPSIS
    本地关键词召回：按查询词在经验库里找最匹配的 EXP 候选（只读，不改账）。

.DESCRIPTION
    作为索引扫描之外的第二路召回：先做字面粗筛（标题/别名/触发词的 bigram、词或标签交集），
    未命中的条目直接跳过；命中条目再走零依赖本地字面相似度（标题/标签/正文分段 bigram + 词集合 Jaccard）精排。
    本质是关键词/字面匹配，不是向量语义理解，对纯近义表述覆盖有限；真向量 embedding 后端为可选预留。
    权重展示从 _索引.md 派生表读取重算值，不回读条目 frontmatter 已废弃的 weight 字段。
    脚本只输出候选排序，不写库、不改计数与权重。

.PARAMETER Vault
    库根目录。默认取脚本所在目录的上一级。

.PARAMETER Query
    查询词（当前任务描述或想复用的场景）。

.PARAMETER TopK
    返回候选条数，默认 5。

.PARAMETER Grain
    可选，只返回指定颗粒度：tactic / rule / principle。

.PARAMETER IncludeDeprecated
    默认不召回「待废弃 / 已归档」条目；显式带上此开关才纳入淘汰与封存条目。

.EXAMPLE
    pwsh ./scripts/semantic-search.ps1 -Vault ./my-vault -Query "不熟的功能先调研再动手" -TopK 5
#>
[CmdletBinding()]
param(
    [string]$Vault,
    [Parameter(Mandatory = $true)][string]$Query,
    [int]$TopK = 5,
    [string]$Grain = '',
    [switch]$IncludeDeprecated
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

# 权重派生物：从 _索引.md 读取重算权重映射，不回读条目 frontmatter 已废弃的 weight 字段。
$indexWeight = @{}
$indexPath = Join-Path $expDir '_索引.md'
if (Test-Path -LiteralPath $indexPath) {
    foreach ($line in ((Read-TextFile -Path $indexPath) -split "`r?`n")) {
        if ($line -notmatch 'EXP-(\d{4})') { continue }
        $rid = "EXP-$($matches[1])"
        foreach ($c in @($line.Trim('|') -split '\|' | ForEach-Object { $_.Trim() })) {
            if ($c -match '^L(\d+)(\(默认\))?$') { $indexWeight[$rid] = [int]$matches[1]; break }
        }
    }
}

# 粗筛：查询与条目标题/别名/触发词在 bigram、英文数字词或标签上任一交集即通过；
# 未命中的条目直接跳过正文抽取与相似度精排，避免全量逐条现算。
function Test-CoarseMatch {
    param([string]$Query, [string]$DocTitle, [string]$DocTags, [string]$DocAlias, [string]$DocTrigger)
    $qBigram = Get-BigramHash (Get-NormalizedText $Query)
    $qWord   = Get-WordHash   (Get-NormalizedText $Query)
    $docNorm = Get-NormalizedText ("$DocTitle $DocAlias $DocTrigger")
    $dBigram = Get-BigramHash $docNorm
    $dWord   = Get-WordHash $docNorm
    foreach ($x in $qBigram) { if ($dBigram.Contains($x)) { return $true } }
    foreach ($x in $qWord)   { if ($dWord.Contains($x))   { return $true } }
    $qt = Split-TagList $Query; $dt = Split-TagList $DocTags
    foreach ($t in $qt) { if ($dt -contains $t) { return $true } }
    return $false
}

$candidates = New-Object System.Collections.Generic.List[object]

Get-ChildItem -LiteralPath $expDir -Filter '*.md' -File -Recurse | ForEach-Object {
    if ($_.Name.StartsWith('_')) { return }
    $fm = Read-FrontMatter $_.FullName
    if ($null -eq $fm) { return }
    $d = $fm.Data
    if ($Grain -ne '' -and $d['grain'] -ne $Grain) { return }
    # 默认淘汰/封存条目不进召回；待评级、已验证、active 仍参与候选。
    if (-not $IncludeDeprecated -and $d['status'] -in @('待废弃', '已归档')) { return }

    $triggerText = (Get-SectionText $fm.Lines '适用场景')
    # 粗筛不过的条目不抽正文、不进精排。
    if (-not (Test-CoarseMatch -Query $Query -DocTitle $d['title'] -DocTags $d['tags'] -DocAlias $d['aliases'] -DocTrigger $triggerText)) { return }

    $docBody = (($triggerText) + ' ' +
        (Get-SectionText $fm.Lines '做法') + ' ' +
        (Get-SectionText $fm.Lines '反例与失效条件') + ' ' + $d['aliases'])

    $score = Get-EntrySimilarity -QueryTitle $Query -QueryTags '' -QueryBody $Query `
        -DocTitle $d['title'] -DocTags $d['tags'] -DocBody $docBody

    $cw = if ($indexWeight.ContainsKey($d['id'])) { $indexWeight[$d['id']] } else { $null }
    $candidates.Add([pscustomobject]@{
        Id       = $d['id']
        Title    = $d['title']
        Grain    = $d['grain']
        Weight   = $cw
        Status   = $d['status']
        Score    = $score
    })
}

$ranked = $candidates | Sort-Object Score -Descending | Select-Object -First $TopK

Write-Host "查询：$Query" -ForegroundColor Cyan
if ($ranked.Count -eq 0) { Write-Host "库内无候选条目。" -ForegroundColor Yellow; exit 0 }

$ranked | ForEach-Object {
    $w = if ($null -ne $_.Weight) { "L$($_.Weight)" } else { '-' }
    Write-Host ("{0,-9} {1,-6} {2,-6} {3}  相似度 {4}" -f $_.Id, $_.Grain, $w, $_.Title, $_.Score)
}
Write-Host "`n提示：关键词召回只给候选排序；是否采用仍按协议 §2.2 做适用性过滤与权重裁决。" -ForegroundColor DarkGray
exit 0
