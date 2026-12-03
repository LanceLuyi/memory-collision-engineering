#!/usr/bin/env pwsh
<#
.SYNOPSIS
    账目一致性回归测试 —— 证明校验器真的抓得住"数字对不上"。

.DESCRIPTION
    为什么需要这个脚本：
      validate.ps1 本身只能证明"当前库是干净的"，不能证明"脏了会被抓"。
      一次真实事故（2026-12-03，见 docs/账目一致性.md §三）就是校验器没报错才漏过去的。
      所以这里主动往一个临时库里注入错误，验证校验器逐条命中——
      把事故变成回归测试，是唯一能保证它不再犯的办法。

    测试的 6 类注入（每类都必须被抓住）：
      1. 索引权重 L9 但 frontmatter weight=8            → ERROR 权重不一致
      2. 索引「5 次」但 frontmatter uses=2               → ERROR 使用次数不一致
      3. 索引「3 胜」但 frontmatter wins=1               → ERROR 胜场不一致
      4. graded_by 写成 机器（非法枚举）                  → ERROR graded_by 非法
      5. graded_by: 主人 但 importance: 待评级            → ERROR 自相矛盾
      6. graded_by: 默认 但索引未标 (默认)                → WARNING

    退出码：0 = 6 类全部按预期命中；1 = 有漏网或有误报。

.EXAMPLE
    pwsh ./scripts/test-accounting.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

# 同 check-bom.ps1：不用 $PSScriptRoot 作 param 默认值，PS 5.1 下取不到。
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$template = Join-Path $repoRoot 'examples/示例库'
$validator = Join-Path $repoRoot 'scripts/validate.ps1'
$noBom = New-Object System.Text.UTF8Encoding($false)
$withBom = New-Object System.Text.UTF8Encoding($true)

# 探测可用的 PowerShell 宿主：Windows PowerShell 5.1 用 powershell.exe，
# PowerShell 7（含 Linux/macOS runner）用 pwsh。
if ($PSVersionTable.PSEdition -eq 'Core') {
    $script:PwshExe = 'pwsh'
    $script:PwshArgs = @()
} else {
    $script:PwshExe = 'powershell.exe'
    $script:PwshArgs = @('-ExecutionPolicy', 'Bypass')
}

function Read-Text { param([string]$P) [System.IO.File]::ReadAllText($P, $noBom) }
function Write-Text { param([string]$P, [string]$T) [System.IO.File]::WriteAllText($P, $T, $withBom) }

function New-Sandbox {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("mce-acct-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    Copy-Item -LiteralPath $template -Destination $tmp -Recurse -Force
    return $tmp
}

function Invoke-Validator {
    param([string]$Vault)
    # 用当前 PowerShell 自己，不要硬编码 powershell.exe ——
    # ubuntu runner 上没有 powershell.exe，只有 pwsh；写死会让 CI 全红而本机全绿，
    # 正好是本项目最忌讳的那种"本机过、CI 挂"反过来。
    $out = & $script:PwshExe @script:PwshArgs -NoProfile -File $validator -Vault $Vault -Strict 2>&1 | Out-String
    return $out
}

$results = New-Object System.Collections.Generic.List[object]

function Test-Case {
    param(
        [string]$Name,
        [string]$Expect,      # 期望出现在输出里的关键词
        [scriptblock]$Mutate
    )
    $tmp = New-Sandbox
    try {
        & $Mutate $tmp
        $out = Invoke-Validator -Vault $tmp
        $hit = $out -match [regex]::Escape($Expect)
        $results.Add([pscustomobject]@{
            Case   = $Name
            Expect = $Expect
            Hit    = $hit
            Detail = if ($hit) { '' } else { ($out -split "`r?`n" | Where-Object { $_ -match 'EXP-|_索引' } | Select-Object -First 3) -join ' / ' }
        })
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ---- 1. 索引权重与 frontmatter 不一致 ----
Test-Case -Name '1 索引权重不一致' -Expect '权重不一致' -Mutate {
    param($v)
    $p = Join-Path $v '10-经验库/_索引.md'
    Write-Text $p ((Read-Text $p) -replace '\| L8 \| active', '| L9 | active')
}

# ---- 2. 索引使用次数与 uses 不一致 ----
Test-Case -Name '2 索引次数不一致' -Expect '使用次数不一致' -Mutate {
    param($v)
    $p = Join-Path $v '10-经验库/_索引.md'
    Write-Text $p ((Read-Text $p) -replace '2 次（1 胜 0 负）', '5 次（1 胜 0 负）')
}

# ---- 3. 索引胜场与 wins 不一致 ----
Test-Case -Name '3 索引胜场不一致' -Expect '胜场不一致' -Mutate {
    param($v)
    $p = Join-Path $v '10-经验库/_索引.md'
    Write-Text $p ((Read-Text $p) -replace '1 次（1 胜 0 负）', '1 次（3 胜 0 负）')
}

# ---- 4. graded_by 非法枚举 ----
Test-Case -Name '4 graded_by 非法' -Expect 'graded_by 非法' -Mutate {
    param($v)
    $p = Join-Path $v '10-经验库/EXP-0001-技术选型先查GitHub.md'
    Write-Text $p ((Read-Text $p) -replace 'graded_by: 主人', 'graded_by: 机器')
}

# ---- 5. 主人定级却仍挂待评级 ----
Test-Case -Name '5 定级与状态矛盾' -Expect 'importance 仍是待评级' -Mutate {
    param($v)
    $p = Join-Path $v '10-经验库/EXP-0001-技术选型先查GitHub.md'
    Write-Text $p ((Read-Text $p) -replace 'importance: A7', 'importance: 待评级')
}

# ---- 6. 默认定级但索引未标 (默认) ----
Test-Case -Name '6 默认标记缺失' -Expect '权重列未标 (默认)' -Mutate {
    param($v)
    $p = Join-Path $v '10-经验库/EXP-0001-技术选型先查GitHub.md'
    Write-Text $p ((Read-Text $p) -replace 'graded_by: 主人', 'graded_by: 默认')
}

# ---- 汇总 ----
Write-Host ''
Write-Host ('账目一致性回归测试：{0} 个用例' -f $results.Count)
Write-Host ('-' * 60)
$failed = 0
foreach ($r in $results) {
    $mark = if ($r.Hit) { 'PASS' } else { 'FAIL' }
    if (-not $r.Hit) { $failed++ }
    Write-Host ('{0}  {1,-22} 期望命中「{2}」' -f $mark, $r.Case, $r.Expect)
    if ($r.Detail) { Write-Host ('      实际输出：{0}' -f $r.Detail) }
}
Write-Host ('-' * 60)

if ($failed -eq 0) {
    Write-Host ('PASS: {0}/{0} 类账目错误全部被校验器抓住' -f $results.Count)
    exit 0
} else {
    Write-Host ('FAIL: {0}/{1} 类错误漏网——校验器有洞' -f $failed, $results.Count)
    exit 1
}
