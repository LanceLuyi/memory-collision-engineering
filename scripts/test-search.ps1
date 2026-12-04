#!/usr/bin/env pwsh
<#
.SYNOPSIS
    召回层回归测试 —— 证明粗筛、状态过滤与派生权重取值按预期工作。

.DESCRIPTION
    为什么需要这个脚本：
      semantic-search.ps1 的粗筛只在查询与标题/别名/触发词有字面交集时才放行，
      状态过滤默认排除待废弃/已归档，权重从派生索引读取。这里主动在临时库里
      改条目、跑召回，验证这些行为真的成立，作为召回层回归测试。

    覆盖用例：
      1. 相关查询粗筛命中，召回目标条目
      2. 无关查询被粗筛过滤，返回「库内无候选条目」
      3. 命中条目权重取自派生索引（L11），不回读条目废弃的 weight 字段
      4. 默认不召回「待废弃」条目
      5. -IncludeDeprecated 开关纳入淘汰/封存条目

    退出码：0 = 全部按预期；1 = 有漏网或误报。

.EXAMPLE
    pwsh ./scripts/test-search.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

# 同 check-bom.ps1：不用 $PSScriptRoot 作 param 默认值，PS 5.1 下取不到。
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$template = Join-Path $repoRoot 'examples/示例库'
$search   = Join-Path $repoRoot 'scripts/semantic-search.ps1'
$noBom    = New-Object System.Text.UTF8Encoding($false)
$withBom  = New-Object System.Text.UTF8Encoding($true)

# 探测可用宿主：5.1 用 powershell.exe，7（含 Linux/macOS runner）用 pwsh。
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
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("mce-search-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    Copy-Item -LiteralPath $template -Destination $tmp -Recurse -Force
    return $tmp
}

function Invoke-Search {
    param([string]$Vault, [string]$Query, [switch]$IncludeDeprecated)
    $cliArgs = @('-NoProfile', '-File', $search, '-Vault', $Vault, '-Query', $Query, '-TopK', '5')
    if ($IncludeDeprecated) { $cliArgs += '-IncludeDeprecated' }
    & $script:PwshExe @script:PwshArgs @cliArgs 2>&1 | Out-String
}

$results = New-Object System.Collections.Generic.List[object]

function Test-Case {
    param(
        [string]$Name,
        [string]$Expect,        # 期望出现（Positive）或不应出现（Negative）的关键词
        [switch]$Negative,
        [switch]$WithDeprecated,
        [scriptblock]$Mutate
    )
    $tmp = New-Sandbox
    try {
        if ($Mutate) { & $Mutate $tmp }
        $out = Invoke-Search -Vault $tmp -Query $ExpectQuery -IncludeDeprecated:$WithDeprecated
        $hit = if ($Negative) { $out -notmatch [regex]::Escape($Expect) } else { $out -match [regex]::Escape($Expect) }
        $results.Add([pscustomobject]@{
            Case   = $Name
            Expect = $Expect
            Hit    = $hit
            Detail = if ($hit) { '' } else { ($out -split "`r?`n" | Where-Object { $_ -match 'EXP-|候选' } | Select-Object -First 3) -join ' / ' }
        })
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 用例 1：相关查询粗筛命中 EXP-0001
$ExpectQuery = '不熟的功能先查开源项目，对比后借鉴设计不复制代码'
Test-Case -Name '1 粗筛命中目标条目' -Expect 'EXP-0001'

# 用例 2：无关查询被粗筛过滤
$ExpectQuery = '今天中午吃什么天气怎么样'
Test-Case -Name '2 无关查询返回空' -Expect '库内无候选条目'

# 用例 3：命中条目权重取自派生索引 L11（不回读废弃 frontmatter weight）
$ExpectQuery = '不熟的功能先调研再决定自研还是借鉴'
Test-Case -Name '3 权重取派生索引 L11' -Expect 'L11'

# 用例 4：默认不召回被标记为「待废弃」的条目
$ExpectQuery = '多步骤、跨文件、需要判断取舍、结果不易自证的任务'
Test-Case -Name '4 默认排除待废弃' -Expect 'EXP-0002' -Negative -Mutate {
    param($v)
    $p = Join-Path $v '10-经验库/EXP-0002-复杂任务先做深入版本.md'
    Write-Text $p ((Read-Text $p) -replace 'status: active', 'status: 待废弃')
}

# 用例 5：带 -IncludeDeprecated 后纳入待废弃条目
Test-Case -Name '5 开关纳入待废弃' -Expect 'EXP-0002' -WithDeprecated -Mutate {
    param($v)
    $p = Join-Path $v '10-经验库/EXP-0002-复杂任务先做深入版本.md'
    Write-Text $p ((Read-Text $p) -replace 'status: active', 'status: 待废弃')
}

# ---- 汇总 ----
Write-Host ''
Write-Host ('召回层回归测试：{0} 个用例' -f $results.Count)
Write-Host ('-' * 60)
$failed = 0
foreach ($r in $results) {
    $mark = if ($r.Hit) { 'PASS' } else { 'FAIL' }
    if (-not $r.Hit) { $failed++ }
    Write-Host ('{0}  {1,-22} 期望「{2}」' -f $mark, $r.Case, $r.Expect)
    if ($r.Detail) { Write-Host ('      实际输出：{0}' -f $r.Detail) }
}
Write-Host ('-' * 60)

if ($failed -eq 0) {
    Write-Host ('PASS: {0}/{0} 召回行为全部符合预期' -f $results.Count)
    exit 0
} else {
    Write-Host ('FAIL: {0}/{1} 个用例不符预期——召回层有洞' -f $failed, $results.Count)
    exit 1
}
