#!/usr/bin/env pwsh
# check-bom.ps1 - verify every .ps1 file is UTF-8 with BOM.
#
# WHY: PowerShell 5.1 reads a BOM-less UTF-8 .ps1 as the system ANSI codepage
# (GBK on zh-CN Windows), which turns Chinese comments and string literals into
# mojibake and fails at parse time with "Unexpected token". PowerShell 7
# defaults to UTF-8, so CI stays green while the local shell breaks - the worst
# possible split. This script is deliberately ASCII-only so it still parses
# under a BOM-less 5.1 and can report the problem instead of dying on it.
#
# Exit 0 = all good; exit 1 = at least one file missing the BOM.

[CmdletBinding()]
param(
    [string]$Root
)

# WHY NOT $PSScriptRoot in the param default: PowerShell 5.1 evaluates param
# defaults before $PSScriptRoot is bound, so the default comes out empty and
# Split-Path throws before this script can report anything. $PSCommandPath is
# bound by then in both 5.1 and 7. This bug used to make the gate unrunnable
# on the very shell it exists to protect.
if ([string]::IsNullOrWhiteSpace($Root)) {
    $Root = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
}

$ErrorActionPreference = 'Stop'
$rootPath = (Resolve-Path -LiteralPath $Root).Path

$bad = New-Object System.Collections.Generic.List[string]
$checked = 0

Get-ChildItem -LiteralPath $rootPath -Filter '*.ps1' -File -Recurse | ForEach-Object {
    if ($_.FullName -match '[\\/]\.git[\\/]') { return }
    $checked++
    $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    if (-not $hasBom) {
        $rel = $_.FullName.Substring($rootPath.Length).TrimStart('\', '/')
        $bad.Add($rel)
    }
}

Write-Host "Checked $checked .ps1 file(s) under $rootPath"
if ($bad.Count -eq 0) {
    Write-Host "PASS: all .ps1 files are UTF-8 with BOM" -ForegroundColor Green
    exit 0
}

Write-Host "FAIL: $($bad.Count) file(s) missing UTF-8 BOM" -ForegroundColor Red
foreach ($b in $bad) { Write-Host " - $b" }
Write-Host ""
Write-Host "Fix: re-save these files as 'UTF-8 with BOM'."
Write-Host "Windows PowerShell 5.1 will misread Chinese text without it."
exit 1
