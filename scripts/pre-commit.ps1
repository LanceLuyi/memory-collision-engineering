#!/usr/bin/env pwsh
<#
.SYNOPSIS
    提交前门禁：编码门禁 → 索引一致性 → 全库校验。脏账本进不了历史。

.DESCRIPTION
    供 git pre-commit 钩子调用（也可手动跑）。顺序：
      1. check-bom.ps1     所有 .ps1 必须 UTF-8 with BOM
      2. build-index -Check 索引必须与条目生成结果一致
      3. validate.ps1      结构 / 账目 / 双链 / 时效全量校验
    任一步退出码非 0 即中止提交。

.PARAMETER Vault
    库根目录。默认取脚本所在目录的上一级。

.EXAMPLE
    pwsh ./scripts/pre-commit.ps1
#>
[CmdletBinding()]
param(
    [string]$Vault
)

if ([string]::IsNullOrWhiteSpace($Vault)) {
    $Vault = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
}

$ErrorActionPreference = 'Stop'
$scripts = $PSScriptRoot

Write-Host "`n[pre-commit] 编码门禁（BOM）" -ForegroundColor Cyan
& (Join-Path $scripts 'check-bom.ps1') -Root $Vault
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "`n[pre-commit] 索引一致性（build-index --check）" -ForegroundColor Cyan
& (Join-Path $scripts 'build-index.ps1') -Vault $Vault -Check
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "`n[pre-commit] 全库校验（validate）" -ForegroundColor Cyan
& (Join-Path $scripts 'validate.ps1') -Vault $Vault
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "`n[pre-commit] 全部通过，可以提交。" -ForegroundColor Green
exit 0
