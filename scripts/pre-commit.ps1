#!/usr/bin/env pwsh
<#
.SYNOPSIS
    提交前门禁：编码门禁 → 派生索引一致性 → 校验器（ERROR 阻断）。

.DESCRIPTION
    与 validate.ps1 的分工：
      - validate.ps1 是体检器：结构/枚举/断链/解析错误报 ERROR，派生漂移等建议项报 WARNING，
        WARNING 不阻断提交。
      - 本门禁是阻断层：只把"必须修对才能入库"的项拦住。顺序：
          1. check-bom.ps1      所有 .ps1 必须 UTF-8 with BOM（阻断）
          2. build-index -Check 派生索引必须与事件行重算一致（阻断；漂移跑 build-index 重建）
          3. validate.ps1       全量/增量校验，仅 ERROR 退出 1，WARNING 放行

    增量：若由 git 钩子触发，取暂存区变更的 EXP 条目文件，以 -Scope 只校验命中条目；
    取不到变更条目（纯文档/脚本改动，或非 git 环境）时回退全量校验。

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

Write-Host "`n[pre-commit] 派生索引一致性（build-index --check）" -ForegroundColor Cyan
& (Join-Path $scripts 'build-index.ps1') -Vault $Vault -Check
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

# 取暂存区变更的经验条目，做增量校验；取不到则全量。
$scope = @()
try {
    $staged = & git -C $Vault diff --cached --name-only --diff-filter=ACM 2>$null
    if ($staged) {
        $scope = @($staged | Where-Object { $_ -match 'EXP-\d{4}' } | ForEach-Object { ($_ -split '[\\/]')[-1] })
    }
} catch { $scope = @() }

Write-Host "`n[pre-commit] 校验器（validate，ERROR 阻断 / WARNING 放行）" -ForegroundColor Cyan
if ($scope.Count -gt 0) {
    Write-Host "  增量范围：$($scope -join ', ')" -ForegroundColor DarkGray
    & (Join-Path $scripts 'validate.ps1') -Vault $Vault -Scope $scope
} else {
    & (Join-Path $scripts 'validate.ps1') -Vault $Vault
}
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "`n[pre-commit] 全部通过，可以提交。" -ForegroundColor Green
exit 0
