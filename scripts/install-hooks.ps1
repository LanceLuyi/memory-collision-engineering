#!/usr/bin/env pwsh
<#
.SYNOPSIS
    把 pre-commit 门禁装进仓库的 git 钩子（.git/hooks/pre-commit）。

.DESCRIPTION
    不装钩子时，门禁只能手动跑；装上后每次 git commit 自动先过
    scripts/pre-commit.ps1。幂等：重复运行只覆盖钩子文件，不重复添加。

    钩子是跨平台 sh 脚本，体内探测 pwsh / powershell.exe 调用本仓库门禁。

.PARAMETER Vault
    库根目录。默认取脚本所在目录的上一级。

.EXAMPLE
    pwsh ./scripts/install-hooks.ps1
#>
[CmdletBinding()]
param(
    [string]$Vault
)

if ([string]::IsNullOrWhiteSpace($Vault)) {
    $Vault = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
}

$ErrorActionPreference = 'Stop'
$vault = (Resolve-Path -LiteralPath $Vault).Path

$gitDir = Join-Path $vault '.git'
if (-not (Test-Path -LiteralPath $gitDir)) {
    Write-Host "FAIL: $vault 不是 git 仓库（缺少 .git/），无法安装钩子。" -ForegroundColor Red
    exit 1
}

$hooksDir = Join-Path $gitDir 'hooks'
New-Item -ItemType Directory -Force -Path $hooksDir | Out-Null
$hookPath = Join-Path $hooksDir 'pre-commit'

# 跨平台 sh 钩子；BOM 会破坏 sh 首行解释，必须 UTF-8 无 BOM。
$hook = @'
#!/bin/sh
# 由 scripts/install-hooks.ps1 安装；调用仓库 pre-commit 门禁。
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
if command -v pwsh >/dev/null 2>&1; then
  exec pwsh -NoProfile -File "$REPO/scripts/pre-commit.ps1"
else
  exec powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$REPO/scripts/pre-commit.ps1"
fi
'@

$noBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($hookPath, $hook, $noBom)

# Linux/macOS 需要可执行位；Windows git 忽略该位，不报错。
if ($IsLinux -or $IsMacOS) {
    & chmod +x $hookPath
}

Write-Host "已安装 git pre-commit 钩子：$hookPath" -ForegroundColor Green
Write-Host "每次 git commit 将自动运行 scripts/pre-commit.ps1 门禁。" -ForegroundColor DarkGray
exit 0
