# Recount.ps1 - 从条目正文的事件行重算计数与权重。
#
# 事件行格式（写在「使用记录」段）：
#   {{use 2026-12-04 | ★4 | 方法有效 | 采用 | agent-a}}
# 字段：日期 | 星级(1–5 或 —) | 归因 | 命中方式 | 记录者(可选)
#
# 权威口径：uses/wins/losses/weight 由事件行累加得出；frontmatter 里的同名字段
# 只是重算后的缓存。这里只做重算，不回写文件。

function Get-ImportanceBase {
    param([string]$Importance)
    if ($Importance -match '^A(\d{1,2})$') { return [int]$matches[1] }
    return 0
}

function Get-EntryRecount {
    param(
        [Parameter(Mandatory = $true)][string]$Body,
        [string]$Importance
    )

    $uses = 0; $wins = 0; $losses = 0; $delta = 0
    $lastUsed = $null
    $events = [regex]::Matches($Body, '(?m)^\{\{use\s+([^}]+)\}\}')

    foreach ($e in $events) {
        $parts = @($e.Groups[1].Value -split '\|' | ForEach-Object { $_.Trim() })
        if ($parts.Count -lt 3) { continue }
        $date = $parts[0]; $star = $parts[1]; $attr = $parts[2]

        $uses++
        if ($attr -eq '方法有效' -and $star -match '(\d)') {
            $n = [int]$matches[1]
            if ($n -ge 3) { $wins++; $delta += $n } else { $losses++; $delta -= $n }
        }
        if ($date -match '^\d{4}-\d{2}-\d{2}$') {
            $d = [datetime]::ParseExact($date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
            if ($null -eq $lastUsed -or $d -gt $lastUsed) { $lastUsed = $d }
        }
    }

    # 基线 = importance 数字（待评级为 0），再叠加事件 delta，最后套 90 天衰减。
    $weight = Get-ImportanceBase $Importance
    $weight = [Math]::Max(0, $weight + $delta)

    if ($null -ne $lastUsed) {
        $idleDays = (Get-Date).Date.Subtract($lastUsed).TotalDays
        if ($idleDays -gt 90) { $weight = [Math]::Max(0, [int][Math]::Floor($weight * 0.9)) }
    }

    return [pscustomobject]@{
        Uses = $uses; Wins = $wins; Losses = $losses
        Weight = $weight; LastUsed = $lastUsed
    }
}
