#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Memory Collision Engineering 校验器 — 结构完整性 / 命名规范 / frontmatter / 链接 / 待办有效期检查。

.DESCRIPTION
    这是本仓库 SOP 的"可执行内核"。它把四条硬约束变成机器可判定的检查：
      1. 结构：三/四层目录存在，文件落在正确的层里
      2. 命名：EXP-四位 / X-三位 / S-YYYY-MM-DD / SA-主题
      3. 内容：frontmatter 必填字段、类型、层级、SA 页必须双链指回
      4. 时效：待办必须带「有效期至」与「到期动作」（源自 Hy-Memory L7 意图过期机制）

    退出码：0 = 通过（可能有 warning）；1 = 有 error。

.PARAMETER Vault
    库根目录。默认取脚本所在目录的上一级（即仓库根）。

.PARAMETER Strict
    把 warning 也当作 error（用于 CI）。

.EXAMPLE
    pwsh ./scripts/validate.ps1
    pwsh ./scripts/validate.ps1 -Vault ./examples/示例库 -Strict
#>
[CmdletBinding()]
param(
    [string]$Vault = (Split-Path -Parent $PSScriptRoot),
    [switch]$Strict
)

$ErrorActionPreference = 'Stop'
$vault = (Resolve-Path -LiteralPath $Vault).Path

# 显式 UTF-8 无 BOM 解码，兼容 PS 5.1 与 PS 7：
#   Get-Content -Encoding UTF8 在 5.1 会把 BOM 当字符，导致首行 `---` 匹配失败。
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Read-TextFile {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, $Utf8NoBom)
}

$issues   = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]

function Add-Issue   { param([string]$m) $script:issues.Add($m) }
function Add-Warning { param([string]$m) $script:warnings.Add($m) }

function Read-FrontMatter {
    param([string]$Path)
    $lines = @((Read-TextFile -Path $Path) -split "`r?`n")
    if ($lines.Count -lt 3 -or $lines[0].Trim() -ne '---') { return $null }
    $end = -1
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '---') { $end = $i; break }
    }
    if ($end -lt 0) { return $null }
    $fm = @{}
    for ($i = 1; $i -lt $end; $i++) {
        $line = $lines[$i]
        if ($line.Trim() -eq '' -or $line -match '^\s*#') { continue }
        if ($line -match '^([A-Za-z0-9_\-]+):\s*(.*)$') {
            $fm[$matches[1]] = $matches[2].Trim().Trim('"').Trim("'")
        }
    }
    return @{ Data = $fm; EndLine = $end; Lines = $lines }
}

function Get-FirstBodyLine {
    param($Fm)
    for ($i = $Fm.EndLine + 1; $i -lt $Fm.Lines.Count; $i++) {
        $t = $Fm.Lines[$i].Trim()
        if ($t -eq '' -or $t -match '^#') { continue }
        return $t
    }
    return $null
}

# ---------- 1. 目录结构 ----------
$layers = @{
    '10-经验库'    = '经验'
    '20-主人资料库' = '主人资料'
    '30-记忆库'    = '记忆'
    '90-判断'      = '判断页'
}
foreach ($layer in $layers.Keys) {
    if (-not (Test-Path -LiteralPath (Join-Path $vault $layer))) {
        Add-Issue "缺少目录 $layer/"
    }
}

# ---------- 2 & 3. 经验库 ----------
$expDir = Join-Path $vault '10-经验库'
if (Test-Path -LiteralPath $expDir) {
    Get-ChildItem -LiteralPath $expDir -Filter '*.md' -File -Recurse | ForEach-Object {
        $rel = $_.FullName.Substring($vault.Length).TrimStart('\','/')
        if ($_.Name.StartsWith('_')) { return }   # _索引.md / _碰撞记录.md 是台账，不做条目校验

        $fm = Read-FrontMatter $_.FullName
        if ($null -eq $fm) { Add-Issue "$rel : 缺少 frontmatter"; return }
        $d = $fm.Data

        foreach ($k in 'id','type','importance','weight','status') {
            if (-not $d.ContainsKey($k)) { Add-Issue "$rel : 缺少字段 $k" }
        }
        if ($d['type'] -and $d['type'] -ne '经验') { Add-Issue "$rel : type 不是 经验" }

        # id 与文件名一致性
        if ($d['id'] -and $_.BaseName -notlike "$($d['id'])-*") {
            Add-Issue "$rel : id 与文件名不一致（$($d['id'])）"
        }
        # 文件名规范 EXP-四位序号-短标题
        if ($_.BaseName -notmatch '^EXP-\d{4}-') {
            Add-Issue "$rel : 文件名不符合 EXP-四位序号-短标题"
        }

        # 定级与状态合法性
        if ($d['importance'] -and $d['importance'] -notmatch '^(A([1-9]|10)|待评级)$') {
            Add-Issue "$rel : importance 非法（$($d['importance'])）"
        }
        if ($d['status'] -and $d['status'] -notmatch '^(待评级|active|待废弃|已归档)$') {
            Add-Issue "$rel : status 非法（$($d['status'])）"
        }
        if ($d['weight'] -and $d['weight'] -notmatch '^\d+$') {
            Add-Issue "$rel : weight 非整数（$($d['weight'])）"
        }
        # 权重与状态的一致性：weight=0 只能处于待评级/待废弃
        if ($d['weight'] -eq '0' -and $d['status'] -notin @('待废弃','待评级')) {
            Add-Issue "$rel : weight=0 但 status 是 $($d['status'])（应为 待废弃 或 待评级）"
        }
        # 待评级不应预先定级
        if ($d['status'] -eq '待评级' -and $d['importance'] -ne '待评级') {
            Add-Issue "$rel : 待评级状态但 importance 已定级"
        }

        # 归档目录一致性
        # 跨平台：Windows 用 \，Linux 用 /
        $inDeprecated = $_.FullName -match '[\\/]99-待废弃[\\/]'
        if ($d['status'] -eq '待废弃' -and -not $inDeprecated) {
            Add-Issue "$rel : 待废弃文件不在 99-待废弃 目录"
        }
        if ($inDeprecated -and $d['status'] -ne '待废弃') {
            Add-Issue "$rel : 位于 99-待废弃 但 status 不是 待废弃"
        }
    }
}

# ---------- 2 & 3. 主人资料库 ----------
$xDir = Join-Path $vault '20-主人资料库'
if (Test-Path -LiteralPath $xDir) {
    Get-ChildItem -LiteralPath $xDir -Filter '*.md' -File -Recurse | ForEach-Object {
        $rel = $_.FullName.Substring($vault.Length).TrimStart('\','/')
        $fm = Read-FrontMatter $_.FullName
        if ($null -eq $fm) { Add-Issue "$rel : 缺少 frontmatter"; return }
        $d = $fm.Data

        if ($_.Name -notmatch '^X-\d{3}-') { Add-Issue "$rel : 文件名不是 X-三位序号-" }
        if ($d['type'] -and $d['type'] -ne '主人资料') { Add-Issue "$rel : type 不是 主人资料" }
        if ($d['id'] -and $_.BaseName -notlike "$($d['id'])-*") {
            Add-Issue "$rel : id 与文件名不一致（$($d['id'])）"
        }
        # 主人资料正文第一行必须是 X｜ 开头（区分事实/推断的表达约定）
        $first = Get-FirstBodyLine $fm
        if ($null -eq $first) {
            Add-Issue "$rel : 正文为空"
        } elseif (-not $first.StartsWith('X')) {
            Add-Issue "$rel : 正文第一个内容行未以 X 开头（$first）"
        }
    }
}

# ---------- 2 & 3. 记忆库 ----------
$sDir = Join-Path $vault '30-记忆库'
if (Test-Path -LiteralPath $sDir) {
    Get-ChildItem -LiteralPath $sDir -Filter '*.md' -File -Recurse | ForEach-Object {
        $rel = $_.FullName.Substring($vault.Length).TrimStart('\','/')
        if ($_.Name -notmatch '^S-') { Add-Issue "$rel : 记忆文件名未以 S- 开头" }
        $fm = Read-FrontMatter $_.FullName
        if ($null -eq $fm) { Add-Issue "$rel : 缺少 frontmatter"; return }
        if ($fm.Data['type'] -and $fm.Data['type'] -ne '记忆') { Add-Issue "$rel : type 不是 记忆" }
        if ($fm.Data['id'] -and $_.BaseName -notlike "$($fm.Data['id'])*") {
            Add-Issue "$rel : id 与文件名不一致（$($fm.Data['id'])）"
        }
    }
}

# ---------- 3. 90-判断/ standing answer 页 ----------
$saDir = Join-Path $vault '90-判断'
if (Test-Path -LiteralPath $saDir) {
    Get-ChildItem -LiteralPath $saDir -Filter '*.md' -File | ForEach-Object {
        $rel = $_.FullName.Substring($vault.Length).TrimStart('\','/')
        if ($_.BaseName -notlike 'SA-*') { Add-Warning "$rel : 文件名不是 SA- 前缀" }
        $body = Read-TextFile -Path $_.FullName
        # SA 页不产生新事实，必须双链指回 EXP/X/S
        if ($body -notmatch '\[\[(EXP-|X-|S-)') {
            Add-Issue "$rel : 无双链指回 EXP/X/S（SA 页不产生新事实）"
        }
    }
}

# ---------- 1. 第四类内容扫描 ----------
$allowedDirs = @('10-经验库','20-主人资料库','30-记忆库','90-判断','.dsh','.obsidian','.git','.github','docs','scripts','examples')
Get-ChildItem -LiteralPath $vault -Directory -Force | Where-Object { $_.Name -notin $allowedDirs } | ForEach-Object {
    Add-Warning "未归类目录：$($_.Name)"
}
# 根目录的 .md：README 属仓库文件而非库内容，需排除
Get-ChildItem -LiteralPath $vault -File -Filter '*.md' | Where-Object { $_.Name -notlike 'README*' } | ForEach-Object {
    Add-Warning "根目录存在非分层笔记：$($_.Name)"
}

# ---------- 4. 待办意图有效期 ----------
$cutoff = (Get-Date).AddDays(-30)
Get-ChildItem -LiteralPath $sDir -Filter 'S-*.md' -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
    $_.Name -match '^S-\d{4}-\d{2}-\d{2}(-[0-9]+)?\.md$' -and $_.LastWriteTime -ge $cutoff
} | ForEach-Object {
    $rel = $_.FullName.Substring($vault.Length).TrimStart('\','/')
    $lines = @((Read-TextFile -Path $_.FullName) -split "`r?`n")
    $inTodo = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^##\s*(未闭环|明日|待外部校验)') { $inTodo = $true; continue }
        if ($lines[$i] -match '^##\s') { $inTodo = $false; continue }
        if ($inTodo -and $lines[$i] -match '^\s*[-*]\s+\S' -and $lines[$i] -notmatch '^\s*[-*]\s*<!--') {
            if ($lines[$i] -notmatch '有效期至') {
                Add-Warning "$rel : 待办缺「有效期至」—— $($lines[$i].Trim().Substring(0, [Math]::Min(40, $lines[$i].Trim().Length)))"
            }
            if ($lines[$i] -notmatch '到期动作') {
                Add-Warning "$rel : 待办缺「到期动作」—— $($lines[$i].Trim().Substring(0, [Math]::Min(40, $lines[$i].Trim().Length)))"
            }
        }
    }
}

# ---------- 输出 ----------
Write-Host "校验目录：$vault" -ForegroundColor Cyan
if ($warnings.Count -gt 0) {
    Write-Host "警告（$($warnings.Count)）：" -ForegroundColor Yellow
    $warnings | ForEach-Object { Write-Host " - $_" }
}
if ($issues.Count -eq 0 -and (-not $Strict -or $warnings.Count -eq 0)) {
    Write-Host "PASS：结构校验通过" -ForegroundColor Green
    exit 0
} elseif ($issues.Count -eq 0) {
    Write-Host "FAIL（-Strict）：存在 $($warnings.Count) 条警告" -ForegroundColor Red
    exit 1
} else {
    Write-Host "FAIL：发现 $($issues.Count) 个问题" -ForegroundColor Red
    $issues | ForEach-Object { Write-Host " - $_" }
    exit 1
}
