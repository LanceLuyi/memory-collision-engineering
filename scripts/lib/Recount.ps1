# Recount.ps1 - 从条目正文的事件行重算计数与权重（纯函数，不依赖当前日期）。
#
# 事件行格式（写在「使用记录」段）：
#   {{use 2026-12-04 | ★4 | 方法有效 | 采用 | agent-a}}
# 字段：日期 | 星级(1–5 或 —) | 归因 | 命中方式 | 记录者(可选)
#
# 口径：
#   - uses   = 合法事件行数。
#   - wins   = 归因「方法有效」且星级 ≥3。
#   - losses = 负向事件；当前归因枚举无负向桶，恒为 0，保留字段供未来扩展。
#              「方法有效」低星只算弱有效，不进负场，避免胜率分子分母自相矛盾。
#   - weight = importance 基线 + Σ(方法有效 ≥3 的星级)；段间衰减见下。
#
# 衰减（纯函数、可复现、叠加）：
#   事件按日期升序重放；相邻两次事件间隔超过 90 天，每满 90 天对当时存量
#   ×0.9（向下取整，下限 0），间隔 180 天即 ×0.9²，依次叠加。最后一次事件
#   之后不再衰减——重算结果只由事件行本身决定，不随运行时刻漂移，-Check 稳定。

$Script:RecountValidAttribution = @('方法有效', '执行偏差', '情境不匹配', '外部因素', '未评级')
$Script:RecountValidHit         = @('采用', '参考', '不适用')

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

    $uses = 0; $wins = 0; $losses = 0
    $lastUsed = $null
    $errors = New-Object System.Collections.Generic.List[string]
    $events = New-Object System.Collections.Generic.List[object]

    $matches = [regex]::Matches($Body, '(?m)^\{\{use\s+([^}]+)\}\}')
    foreach ($m in $matches) {
        $raw = $m.Groups[1].Value.Trim()
        $parts = @($raw -split '\|' | ForEach-Object { $_.Trim() })

        if ($parts.Count -lt 3) {
            $errors.Add("事件行字段不足（需 日期|星级|归因[|命中方式|记录者]）：{{use $raw}}")
            continue
        }

        $dateText = $parts[0]; $starText = $parts[1]; $attr = $parts[2]
        $hit = if ($parts.Count -ge 4) { $parts[3] } else { '' }

        $date = $null
        if ($dateText -match '^\d{4}-\d{2}-\d{2}$') {
            try { $date = [datetime]::ParseExact($dateText, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) }
            catch { $date = $null }
        }
        if ($null -eq $date) {
            $errors.Add("事件行日期非法（应为 YYYY-MM-DD）：{{use $raw}}")
            continue
        }

        $star = $null
        $starClean = ($starText -replace '★', '').Trim()
        if ($starClean -ne '—' -and $starClean -ne '-') {
            if ($starClean -match '^(\d)$') { $star = [int]$matches[1] }
            if ($null -eq $star -or $star -lt 1 -or $star -gt 5) {
                $errors.Add("事件行星级非法（1–5 或 —）：{{use $raw}}")
                continue
            }
        }

        if ($attr -notin $Script:RecountValidAttribution) {
            $errors.Add("事件行归因非法（$attr），允许 $($Script:RecountValidAttribution -join '/')：{{use $raw}}")
            continue
        }
        if ($hit -ne '' -and $hit -notin $Script:RecountValidHit) {
            $errors.Add("事件行命中方式非法（$hit），允许 $($Script:RecountValidHit -join '/')：{{use $raw}}")
            continue
        }

        $events.Add([pscustomobject]@{ Date = $date; Star = $star; Attr = $attr; Hit = $hit })
    }

    # 按日期升序重放，保证衰减段间叠加顺序确定。
    $sorted = @($events | Sort-Object Date)

    $weight = Get-ImportanceBase $Importance
    $prevDate = $null
    foreach ($ev in $sorted) {
        # 段间衰减：距上一次使用沉睡超过 90 天，每满 90 天对存量 ×0.9（叠加）。
        if ($null -ne $prevDate) {
            $idleDays = $ev.Date.Subtract($prevDate).TotalDays
            if ($idleDays -gt 90) {
                $periods = [int][Math]::Floor($idleDays / 90)
                $factor = [Math]::Pow(0.9, $periods)
                $weight = [Math]::Max(0, [int][Math]::Floor($weight * $factor))
            }
        }

        $uses++
        if ($ev.Attr -eq '方法有效' -and $null -ne $ev.Star -and $ev.Star -ge 3) {
            $wins++
            $weight += $ev.Star
        }
        # 方法有效 ≤2 星为弱有效：不计负场、不加权；其余归因不动权重。

        $prevDate = $ev.Date
        if ($null -eq $lastUsed -or $ev.Date -gt $lastUsed) { $lastUsed = $ev.Date }
    }

    $weight = [Math]::Max(0, $weight)

    return [pscustomobject]@{
        Uses    = $uses
        Wins    = $wins
        Losses  = $losses
        Weight  = $weight
        LastUsed = $lastUsed
        Errors  = @($errors)
    }
}
