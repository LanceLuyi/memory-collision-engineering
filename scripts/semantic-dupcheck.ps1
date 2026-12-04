#!/usr/bin/env pwsh
<#
.SYNOPSIS
    本地关键词查重：内容级字面相似度排查，提示可能重复、应合并的经验条目（只读）。

.DESCRIPTION
    validate.ps1 现有查重只比对标题字符 Jaccard；本脚本补一路正文字面相似度（标题/标签/正文分段加权），
    覆盖"标题不同但做法/场景高度重合"的重复条目。它是关键词级匹配，不是向量语义理解；
    命中后给 WARNING，人工确认是否合并。

.PARAMETER Vault
    库根目录。默认取脚本所在目录的上一级。

.PARAMETER Threshold
    相似度阈值，默认 0.55（按本地零依赖算法标定：同标题同标签近似条目约 0.70，无关条目约 0.05）。

.PARAMETER Strict
    把超阈值重复按 ERROR 退出（默认仅 WARNING，不阻断流程）。

.EXAMPLE
    pwsh ./scripts/semantic-dupcheck.ps1 -Vault ./my-vault
#>
[CmdletBinding()]
param(
    [string]$Vault,
    [double]$Threshold = 0.55,
    [switch]$Strict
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

function Get-SectionText {
    param([string[]]$Lines, [string]$Heading)
    $in = $false; $buf = New-Object System.Collections.Generic.List[string]
    foreach ($line in $Lines) {
        if ($line -match '^##\s') { $in = ($line -match [regex]::Escape($Heading)); continue }
        if ($in) { $buf.Add($line) }
    }
    return ($buf -join ' ')
}

$entries = New-Object System.Collections.Generic.List[object]
Get-ChildItem -LiteralPath $expDir -Filter '*.md' -File -Recurse | ForEach-Object {
    if ($_.Name.StartsWith('_')) { return }
    $fm = Read-FrontMatter $_.FullName
    if ($null -eq $fm) { return }
    $d = $fm.Data
    $docBody = ((Get-SectionText $fm.Lines '适用场景') + ' ' +
        (Get-SectionText $fm.Lines '做法') + ' ' +
        (Get-SectionText $fm.Lines '反例与失效条件') + ' ' + $d['aliases'])
    $entries.Add([pscustomobject]@{ Id = $d['id']; Title = $d['title']; Tags = $d['tags']; Body = $docBody })
}

$warnings = New-Object System.Collections.Generic.List[string]
for ($i = 0; $i -lt $entries.Count; $i++) {
    for ($j = $i + 1; $j -lt $entries.Count; $j++) {
        $a = $entries[$i]; $b = $entries[$j]
        $score = Get-EntrySimilarity -QueryTitle $a.Title -QueryTags $a.Tags -QueryBody $a.Body `
            -DocTitle $b.Title -DocTags $b.Tags -DocBody $b.Body
        if ($score -ge $Threshold) {
            $warnings.Add(("内容相似度 {0}：{1}（{2}）↔ {3}（{4}），查重后考虑合并" -f $score, $a.Id, $a.Title, $b.Id, $b.Title))
        }
    }
}

Write-Host "关键词查重：扫描 $($entries.Count) 条经验，阈值 $Threshold" -ForegroundColor Cyan
if ($warnings.Count -eq 0) {
    Write-Host "PASS：未发现高相似重复条目。" -ForegroundColor Green
    exit 0
}
$warnings | ForEach-Object { Write-Host " - $_" -ForegroundColor Yellow }
if ($Strict) { exit 1 }
Write-Host "WARNING：$($warnings.Count) 对条目疑似重复，请人工确认是否合并。" -ForegroundColor Yellow
exit 0
