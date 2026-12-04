#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Memory Collision Engineering 校验器 — 结构完整性 / 命名规范 / frontmatter / 链接 / 时效 / 经验质量检查。

.DESCRIPTION
    这是本仓库 SOP 的"可执行内核"。它把硬约束变成机器可判定的检查：
      1. 结构：四层目录存在，文件落在正确的层里
      2. 命名：EXP-四位 / X-三位 / S-YYYY-MM-DD / SA-主题；id 与文件名一致
      3. 内容：frontmatter 必填字段、枚举合法、计数一致、SA 页必须双链指回
      4. 时效：待办必须带「有效期至」与「到期动作」；经验需定期复核
      5. 质量：段落齐全、候选有来源双链、索引完整、重复条目提示、长期未使用提示
      6. 派生一致性：索引是 build-index 生成的派生物；与条目不符给 WARNING 并提示重建
      7. 定级来源：graded_by ∈ {默认, 主人}；主人定级不得仍挂待评级；默认定级超 14 天提示复核

    退出码：0 = 通过（可能有 warning）；1 = 有 error（Strict 下 warning 也算 error）。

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
    [string]$Vault,
    [switch]$Strict,
    [string[]]$Scope
)

# 注意：不要写成 param([string]$Vault = (Split-Path -Parent $PSScriptRoot))。
# PowerShell 5.1 在求值 param 默认值时 $PSScriptRoot 尚未绑定，会得到空字符串，
# Split-Path 直接抛错——脚本还没开始跑就死了。$PSCommandPath 在两个版本里都已绑定。
if ([string]::IsNullOrWhiteSpace($Vault)) {
    $Vault = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
}

$ErrorActionPreference = 'Stop'
$vault = (Resolve-Path -LiteralPath $Vault).Path

# 显式 UTF-8 无 BOM 解码，兼容 PS 5.1 与 PS 7：
#   Get-Content -Encoding UTF8 在 5.1 会把 BOM 当字符，导致首行 `---` 匹配失败。
. (Join-Path $PSScriptRoot 'lib\Recount.ps1')

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Read-TextFile {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path, $Utf8NoBom)
}

$issues    = New-Object System.Collections.Generic.List[string]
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

function Parse-Date {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    try {
        return [datetime]::ParseExact($Value, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    } catch {
        return $null
    }
}

function Test-DateField {
    param([string]$Value)
    return $null -ne (Parse-Date $Value)
}

function Get-DateOrNull {
    param([string]$Value)
    return Parse-Date $Value
}

# 枚举约定（与 docs/库规范.md §4.1 保持一致）
# 注：outcome 字段已废止——它与「归因」语义重复，且「失败教训」的 wins 计法无定义。
#     经验的性质由 grain（颗粒度）+ 使用记录的「归因」共同表达。
$ValidGrain     = @('tactic', 'rule', 'principle')
$ValidConfidence = @('单次有效', '多次复现', '稳定成熟')
$ValidStatus    = @('待评级', '已验证', 'active', '待废弃', '已归档')
$ValidAttribution = @('方法有效', '执行偏差', '情境不匹配', '外部因素', '未评级')
# graded_by：谁定的级。
#   默认 = 系统按 docs/定级定星规则.md 的四维打分给出的建议级，主人未确认。
#   主人 = 主人亲自定级，优先级最高，默认值作废。
# 为什么必须分：不标的话三个月后没人记得这个 A7 是主人拍的还是机器猜的。
$ValidGradedBy = @('默认', '主人')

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
$expEntries = @{}   # id -> 文件信息（路径、标题、tags）
if (Test-Path -LiteralPath $expDir) {
    $expFiles = Get-ChildItem -LiteralPath $expDir -Filter '*.md' -File -Recurse
    foreach ($file in $expFiles) {
        $rel = $file.FullName.Substring($vault.Length).TrimStart('\','/')
        if ($file.Name.StartsWith('_')) { continue }   # 台账文件不做条目校验
        if ($file.FullName -match '[\\/]碰撞记录[\\/]') { continue }   # 碰撞分片台账不做条目校验
        # -Scope 增量模式：只校验指定的条目文件（相对路径或文件名命中其一即可）。
        if ($Scope -and $Scope.Count -gt 0) {
            $inScope = $false
            foreach ($s in $Scope) { if ($rel -eq $s -or $file.Name -eq $s -or $file.BaseName -like "$s-*") { $inScope = $true; break } }
            if (-not $inScope) { continue }
        }

        $fm = Read-FrontMatter $file.FullName
        if ($null -eq $fm) { Add-Issue "$rel : 缺少 frontmatter"; continue }
        $d = $fm.Data
        $body = Read-TextFile -Path $file.FullName

        foreach ($k in 'id','type','importance','weight','status','grain','confidence','uses','wins','losses','created','updated','graded_by') {
            if (-not $d.ContainsKey($k) -or [string]::IsNullOrWhiteSpace($d[$k])) { Add-Issue "$rel : 缺少字段 $k" }
        }
        if ($d.ContainsKey('outcome') -and -not [string]::IsNullOrWhiteSpace($d['outcome'])) {
            Add-Warning "$rel : outcome 字段已废止（与「归因」重复），请删除"
        }
        if ($d['type'] -and $d['type'] -ne '经验') { Add-Issue "$rel : type 不是 经验" }

        # id 与文件名一致性
        if ($d['id'] -and $file.BaseName -notlike "$($d['id'])-*") {
            Add-Issue "$rel : id 与文件名不一致（$($d['id'])）"
        }
        # 文件名规范 EXP-四位序号-短标题
        if ($file.BaseName -notmatch '^EXP-\d{4}-') {
            Add-Issue "$rel : 文件名不符合 EXP-四位序号-短标题"
        }

        # 枚举合法性
        if ($d['grain'] -and $d['grain'] -notin $ValidGrain) {
            Add-Issue "$rel : grain 非法（$($d['grain'])），允许 $($ValidGrain -join '/')"
        }
        if ($d['confidence'] -and $d['confidence'] -notin $ValidConfidence) {
            Add-Issue "$rel : confidence 非法（$($d['confidence'])），允许 $($ValidConfidence -join '/')"
        }
        if ($d['importance'] -and $d['importance'] -notmatch '^(A([1-9]|10)|待评级)$') {
            Add-Issue "$rel : importance 非法（$($d['importance'])）"
        }

        # ---- 定级来源（graded_by / graded_at）----
        # 见 docs/定级定星规则.md §五
        if ($d['graded_by'] -and $d['graded_by'] -notin $ValidGradedBy) {
            Add-Issue "$rel : graded_by 非法（$($d['graded_by'])），允许 $($ValidGradedBy -join '/')"
        }
        # 主人定过级，却还挂在「待评级」——自相矛盾：要么是没定级，要么是没改状态
        if ($d['graded_by'] -eq '主人' -and $d['importance'] -eq '待评级') {
            Add-Issue "$rel : graded_by=主人 但 importance 仍是待评级（定级了就必须同时改状态与 weight）"
        }
        # 默认定级的条目进入 active 后，超过 14 天没被主人确认 → 提示复核。
        # 这不是催办，是防止机器给的判断放着不管、久了就取得了和主人亲定一样的权威。
        if ($d['graded_by'] -eq '默认' -and $d['status'] -eq 'active') {
            $gradedAt = Get-DateOrNull $d['graded_at']
            if ($null -ne $gradedAt) {
                $gradedAge = (Get-Date).Date.Subtract($gradedAt).TotalDays
                if ($gradedAge -gt 14) {
                    Add-Warning "$rel : 默认定级已超 14 天（graded_at=$($d['graded_at'])），请主人复核或确认"
                }
            } else {
                Add-Warning "$rel : graded_by=默认 且 status=active，但缺 graded_at（无法判断是否该复核）"
            }
        }
        if ($d['status'] -and $d['status'] -notin $ValidStatus) {
            Add-Issue "$rel : status 非法（$($d['status'])），允许 $($ValidStatus -join '/')"
        }

        # 计数一致性
        foreach ($n in 'uses','wins','losses','weight') {
            if ($d[$n] -and $d[$n] -notmatch '^\d+$') { Add-Issue "$rel : $n 非整数（$($d[$n])）" }
        }
        if ($d['wins'] -match '^\d+$' -and $d['uses'] -match '^\d+$' -and [int]$d['wins'] -gt [int]$d['uses']) {
            Add-Issue "$rel : wins（$($d['wins'])）大于 uses（$($d['uses'])）"
        }
        if ($d['losses'] -match '^\d+$' -and $d['uses'] -match '^\d+$' -and [int]$d['losses'] -gt [int]$d['uses']) {
            Add-Issue "$rel : losses（$($d['losses'])）大于 uses（$($d['uses'])）"
        }

        # 事件行重算 vs frontmatter 缓存：属可重算偏差 → WARNING，提示 build-index 回填。
        $rec = Get-EntryRecount -Body $body -Importance $d['importance']
        foreach ($pair in @(@('uses', $rec.Uses), @('wins', $rec.Wins), @('losses', $rec.Losses), @('weight', $rec.Weight))) {
            $k = $pair[0]; $v = $pair[1]
            if ($d[$k] -match '^\d+$' -and [int]$d[$k] -ne $v) {
                Add-Warning "$rel : $k 与事件行重算不符（缓存 $($d[$k])，重算 $v），跑 build-index.ps1 回填"
            }
        }

        # 权重与状态一致性：weight=0 只能处于待评级/待废弃
        if ($d['weight'] -eq '0' -and $d['status'] -notin @('待废弃','待评级')) {
            Add-Issue "$rel : weight=0 但 status 是 $($d['status'])（应为 待废弃 或 待评级）"
        }
        # 待评级条目可以有「建议级」，但必须说明这个级是谁给的（graded_by）。
        # 生命周期状态与重要度是两件事：允许待评级条目带 importance，定级来源由 graded_by 标明。
        # 状态与证据一致性（P1：晋升不依赖 uses，而依赖证据 + 人工确认）
        #   已验证 / active 的条目必须挂来源 S- 双链，否则"已验证"没有依据。
        if ($d['status'] -in @('已验证','active') -and $body -notmatch '\[\[S-') {
            Add-Issue "$rel : status=$($d['status']) 但证据段未双链来源 S- 记忆（晋升需证据支撑）"
        }
        # 已验证 / active 的权重必须为正（weight=0 只属于 待评级 / 待废弃）
        if ($d['status'] -in @('已验证','active') -and $d['weight'] -eq '0') {
            Add-Issue "$rel : status=$($d['status']) 但 weight=0（晋升后权重必须为正）"
        }
        # 已验证 的条目不应长期无复核记录
        if ($d['status'] -eq '已验证' -and -not $d.ContainsKey('last_validated')) {
            Add-Warning "$rel : status=已验证 但缺 last_validated（晋升需人工复核记录）"
        }

        # 日期格式
        foreach ($df in 'created','updated','last_used','last_validated','valid_until','graded_at') {
            if ($d.ContainsKey($df) -and -not [string]::IsNullOrWhiteSpace($d[$df]) -and -not (Test-DateField $d[$df])) {
                Add-Issue "$rel : $df 日期格式非法（$($d[$df])），应为 YYYY-MM-DD"
            }
        }

        # 归档目录一致性（跨平台路径分隔符）
        $inDeprecated = $file.FullName -match '[\\/]99-待废弃[\\/]'
        if ($d['status'] -eq '待废弃' -and -not $inDeprecated) {
            Add-Issue "$rel : 待废弃文件不在 99-待废弃 目录"
        }
        if ($inDeprecated -and $d['status'] -ne '待废弃') {
            Add-Issue "$rel : 位于 99-待废弃 但 status 不是 待废弃"
        }

        # ---- 质量层 WARNING ----
        # 段落齐全：核心三段对所有条目强制；
        # 「反例与失效条件」只对 rule / principle 强制——
        #   tactic 级经验是"明确场景下的具体做法"，边界已写在「适用场景」里，
        #   强求反例只会逼人编一个假反例，比没有更糟。
        $requiredSections = @('适用场景','做法','证据')
        if ($d['grain'] -in @('rule','principle')) {
            $requiredSections += '反例与失效条件'
        }
        foreach ($section in $requiredSections) {
            if ($body -notmatch "(?m)^##\s*$section") {
                Add-Warning "$rel : 缺少章节「## $section」"
            }
        }
        # 明确不校验的段落：前提条件 / 预期结果 / 实际结果
        #   这三段是"事后填"的（实际结果只有用过才知道），
        #   而校验发生在条目刚建时。强制校验等于逼人编造。
        # 候选条目必须挂来源 S 双链
        if ($d['status'] -eq '待评级' -and $body -notmatch '\[\[S-') {
            Add-Warning "$rel : 待评级候选未双链来源 S- 记忆（证据段应挂 [[S-YYYY-MM-DD]]）"
        }
        # 时效与复核
        $today = Get-Date
        $validUntil = Get-DateOrNull $d['valid_until']
        if ($null -ne $validUntil -and $validUntil -lt $today.Date) {
            Add-Warning "$rel : valid_until（$($d['valid_until'])）已过期，需复核后续期"
        }
        $lastValidated = Get-DateOrNull $d['last_validated']
        if ($null -ne $lastValidated -and $today.Subtract($lastValidated).TotalDays -gt 90) {
            Add-Warning "$rel : 超过 90 天未复核（last_validated=$($d['last_validated'])）"
        }
        $lastUsed = Get-DateOrNull $d['last_used']
        if ($null -ne $lastUsed -and $d['status'] -in @('active','已验证') -and $today.Subtract($lastUsed).TotalDays -gt 180) {
            Add-Warning "$rel : 成熟条目超过 180 天未使用（last_used=$($d['last_used'])），考虑降级或归档"
        }
        $created = Get-DateOrNull $d['created']
        if ($null -ne $created -and $d['status'] -eq '待评级' -and $today.Subtract($created).TotalDays -gt 30) {
            Add-Warning "$rel : 候选条目滞留待评级超过 30 天，需晋升、降级或关闭"
        }

        if ($d['id']) { $expEntries[$d['id']] = @{
            Path = $file.FullName; Rel = $rel; Title = $d['title']; Tags = $d['tags']
            Weight = $d['weight']; Status = $d['status']; Uses = $d['uses']
            Wins = $d['wins']; Losses = $d['losses']; GradedBy = $d['graded_by']; Importance = $d['importance']
        } }
    }

    # ---- 索引完整性 + 派生一致性 ----
    # _索引.md 是 build-index.ps1 生成的派生物：条目 frontmatter 是权威源。
    # 索引与条目不符属"可重算偏差"，给 WARNING 并提示重建，不再判 ERROR；
    # 条目 frontmatter 内部的计数/枚举矛盾仍由上面的检查项报 ERROR。
    $indexPath = Join-Path $expDir '_索引.md'
    if (Test-Path -LiteralPath $indexPath) {
        $indexBody = Read-TextFile -Path $indexPath
        $indexedIds = [regex]::Matches($indexBody, 'EXP-\d{4}') | ForEach-Object { $_.Value } | Sort-Object -Unique
        foreach ($id in $expEntries.Keys) {
            if ($indexedIds -notcontains $id) {
                Add-Warning "$($expEntries[$id].Rel) : 未登记进 _索引.md（没进索引视为未入库）"
            }
        }
        foreach ($id in $indexedIds) {
            if (-not $expEntries.ContainsKey($id)) {
                Add-Warning "_索引.md : 指向不存在的条目 $id"
            }
        }

        # 逐行解析索引表格，与条目 frontmatter 缓存比对（派生索引漂移提示）
        foreach ($line in ($indexBody -split "`r?`n")) {
            $t = $line.Trim()
            if (-not $t.StartsWith('|')) { continue }
            if ($t -match '^\|[\s\-:\|]+\|$') { continue }        # 表头分隔行
            if ($t -notmatch 'EXP-(\d{4})') { continue }
            $rowId = "EXP-$($matches[1])"
            if (-not $expEntries.ContainsKey($rowId)) { continue } # 上面已报

            $cells = @($t.Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
            $e = $expEntries[$rowId]

            # 权重列：L12 或 L12(默认)
            $wCell = $null; $markedDefault = $false
            foreach ($c in $cells) {
                if ($c -match '^L(\d+)(\(默认\))?$') {
                    $wCell = [int]$matches[1]
                    $markedDefault = [bool]$matches[2]
                    break
                }
            }
            if ($null -eq $wCell) {
                Add-Warning "_索引.md : $rowId 权重列无法解析（应为 L{n} 或 L{n}(默认)）"
            } else {
                if ($e.Weight -match '^\d+$' -and $wCell -ne [int]$e.Weight) {
                    Add-Warning "_索引.md : $rowId 权重与条目不符（索引 L$wCell，frontmatter weight=$($e.Weight)），跑 build-index.ps1 重建"
                }
                # 只有真给了建议级（importance 不是待评级）才要求标 (默认)。
                # 刚建的空骨架是 待评级 / L0，(默认) 标在它身上没有意义。
                if ($e.GradedBy -eq '默认' -and $markedDefault -eq $false -and $e.Importance -ne '待评级') {
                    Add-Warning "_索引.md : $rowId 为默认定级，但权重列未标 (默认)——不标就分不清这级是机器猜的还是主人定的"
                }
                if ($e.GradedBy -eq '主人' -and $markedDefault) {
                    Add-Warning "_索引.md : $rowId 已由主人定级，但索引仍标 (默认)，跑 build-index.ps1 重建"
                }
            }

            # 使用次数列：N 次 或 N 次（M 胜 K 负）
            $uCell = $null; $wiCell = $null; $loCell = $null
            foreach ($c in $cells) {
                if ($c -match '^(\d+)\s*次(?:（(\d+)\s*胜\s*(\d+)\s*负）)?$') {
                    $uCell = [int]$matches[1]
                    if ($matches[2]) { $wiCell = [int]$matches[2] }
                    if ($matches[3]) { $loCell = [int]$matches[3] }
                    break
                }
            }
            if ($null -eq $uCell) {
                Add-Warning "_索引.md : $rowId 使用次数列无法解析（应为 N 次 或 N 次（M 胜 K 负））"
            } else {
                if ($e.Uses -match '^\d+$' -and $uCell -ne [int]$e.Uses) {
                    Add-Warning "_索引.md : $rowId 次数与条目不符（索引 $uCell 次，frontmatter uses=$($e.Uses)），跑 build-index.ps1 重建"
                }
                if ($null -ne $wiCell -and $e.Wins -match '^\d+$' -and $wiCell -ne [int]$e.Wins) {
                    Add-Warning "_索引.md : $rowId 胜场与条目不符（索引 $wiCell 胜，frontmatter wins=$($e.Wins)），跑 build-index.ps1 重建"
                }
                if ($null -ne $loCell -and $e.Losses -match '^\d+$' -and $loCell -ne [int]$e.Losses) {
                    Add-Warning "_索引.md : $rowId 负场与条目不符（索引 $loCell 负，frontmatter losses=$($e.Losses)），跑 build-index.ps1 重建"
                }
            }
        }
    }

    # ---- 重复条目检测（标题归一化后高相似提示）----
    function Normalize-Title {
        param([string]$Title)
        if ([string]::IsNullOrWhiteSpace($Title)) { return '' }
        $t = $Title.ToLower() -replace 'exp-\d{4}', '' -replace '[\s\-_/｜|，,。.、:：（）()]+', ''
        return $t
    }
    $ids = @($expEntries.Keys)
    for ($i = 0; $i -lt $ids.Count; $i++) {
        for ($j = $i + 1; $j -lt $ids.Count; $j++) {
            $a = Normalize-Title $expEntries[$ids[$i]].Title
            $b = Normalize-Title $expEntries[$ids[$j]].Title
            if ($a -eq '' -or $b -eq '') { continue }
            $setA = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($ch in $a.ToCharArray()) { [void]$setA.Add([string]$ch) }
            $setB = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($ch in $b.ToCharArray()) { [void]$setB.Add([string]$ch) }
            $inter = 0
            foreach ($ch in $setA) { if ($setB.Contains($ch)) { $inter++ } }
            $union = $setA.Count + $setB.Count - $inter
            if ($union -gt 0) {
                $jaccard = $inter / $union
                if ($jaccard -ge 0.85) {
                    Add-Warning "标题高度相似：$($ids[$i]) 与 $($ids[$j])（Jaccard $([math]::Round($jaccard,2))），查重后考虑合并"
                }
            }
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
$allowedDirs = @('10-经验库','20-主人资料库','30-记忆库','90-判断','.dsh','.obsidian','.git','.github','.vscode','docs','scripts','examples')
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

# ---------- 双链断链校验 ----------
# 收集现存条目的 id 与文件名，核对正文 [[链接]] 的目标是否真实存在。
# 注意：这里只校验"目标文件在不在"，不校验链接内容对不对——内容可信度不在本校验器职责内。
$knownIds = [System.Collections.Generic.HashSet[string]]::new()
$knownNames = [System.Collections.Generic.HashSet[string]]::new()
Get-ChildItem -LiteralPath $vault -Filter '*.md' -File -Recurse | Where-Object {
    $_.FullName -notmatch '[\\/]\.git[\\/]' -and $_.FullName -notmatch '[\\/]\.dsh[\\/]模板[\\/]'
} | ForEach-Object {
    $fm = Read-FrontMatter $_.FullName
    if ($null -ne $fm -and $fm.Data['id']) { [void]$knownIds.Add($fm.Data['id']) }
    [void]$knownNames.Add($_.BaseName)
}

Get-ChildItem -LiteralPath $vault -Filter '*.md' -File -Recurse | Where-Object {
    $_.FullName -notmatch '[\\/]\.git[\\/]' -and $_.FullName -notmatch '[\\/]\.dsh[\\/]模板[\\/]'
} | ForEach-Object {
    $rel = $_.FullName.Substring($vault.Length).TrimStart('\','/')
    $body = Read-TextFile -Path $_.FullName
    foreach ($m in [regex]::Matches($body, '\[\[([^\]|#]+)(?:\|[^\]]*)?\]\]')) {
        $target = $m.Groups[1].Value.Trim()
        if ([string]::IsNullOrWhiteSpace($target)) { continue }
        # 只校验条目型双链；标题锚点、外部链接、占位符模板不在此列
        if ($target -notmatch '^(EXP-|X-|S-|SA-)') { continue }
        if ($target -match 'YYYY-MM-DD') { continue }
        # 形如 [[EXP-]] 的纯前缀骨架是写法示意，不是真实链接
        $stem = $target -replace '^(EXP-|X-|S-|SA-)',''
        if ([string]::IsNullOrWhiteSpace($stem)) { continue }
        if ($knownIds.Contains($target) -or $knownNames.Contains($target)) { continue }
        $prefixHit = $false
        foreach ($n in $knownNames) { if ($n -eq $target -or $n -like "$target-*") { $prefixHit = $true; break } }
        if (-not $prefixHit) { Add-Warning "双链断链：$rel 引用的 [[$target]] 目标文件不存在" }
    }
}

# ---------- 输出 ----------
Write-Host "校验目录：$vault" -ForegroundColor Cyan
if ($warnings.Count -gt 0) {
    Write-Host "警告（$($warnings.Count)）：" -ForegroundColor Yellow
    $warnings | ForEach-Object { Write-Host " - $_" }
}
if ($issues.Count -eq 0 -and (-not $Strict -or $warnings.Count -eq 0)) {
    Write-Host "PASS：结构与质量校验通过" -ForegroundColor Green
    exit 0
} elseif ($issues.Count -eq 0) {
    Write-Host "FAIL（-Strict）：存在 $($warnings.Count) 条警告" -ForegroundColor Red
    exit 1
} else {
    Write-Host "FAIL：发现 $($issues.Count) 个问题" -ForegroundColor Red
    $issues | ForEach-Object { Write-Host " - $_" }
    exit 1
}
