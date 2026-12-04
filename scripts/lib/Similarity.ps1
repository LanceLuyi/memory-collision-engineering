# Similarity.ps1 - 零依赖本地字面相似度函数库，供关键词召回与关键词查重脚本复用。
#
# 默认后端不依赖任何模型或外部服务：标题 / 标签 / 正文分段算 Jaccard 后加权组合，
# 本质是关键词/字面匹配，不是向量语义理解；可复现、离线运行。真向量 embedding 后端为可选预留。

function Get-NormalizedText {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return ($Text.ToLower() -replace '[\s\-_/｜|，,。.、:：（）()【】\[\]""''!！?？]+', '')
}

function Get-BigramHash {
    param([string]$Text)
    $set = [System.Collections.Generic.HashSet[string]]::new()
    if ($null -eq $Text -or $Text.Length -lt 2) { return $set }
    for ($i = 0; $i -lt ($Text.Length - 1); $i++) {
        [void]$set.Add($Text.Substring($i, 2))
    }
    return $set
}

function Get-WordHash {
    param([string]$Text)
    $set = [System.Collections.Generic.HashSet[string]]::new()
    if ($null -eq $Text) { return $set }
    foreach ($m in [regex]::Matches($Text, '[a-z0-9]+')) { [void]$set.Add($m.Value) }
    return $set
}

function Get-Jaccard {
    param($A, $B)
    if ($A.Count -eq 0 -and $B.Count -eq 0) { return 0.0 }
    $inter = 0
    foreach ($x in $A) { if ($B.Contains($x)) { $inter++ } }
    $union = $A.Count + $B.Count - $inter
    if ($union -le 0) { return 0.0 }
    return $inter / $union
}

function Split-TagList {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return @() }
    return @($Raw -split ',' | ForEach-Object { ($_.Trim().Trim('[', ']', '"', "'")) } | Where-Object { $_ })
}

# 条目级相似度：标题 0.35 + 标签 0.25 + 正文 bigram 0.25 + 英文数字词 0.15。
# 标题与标签是强信号，单独加权；正文 bigram 兜底近义表述。
function Get-EntrySimilarity {
    param(
        [string]$QueryTitle,
        [string]$QueryTags,
        [string]$QueryBody,
        [string]$DocTitle,
        [string]$DocTags,
        [string]$DocBody
    )
    $title = Get-Jaccard (Get-BigramHash (Get-NormalizedText $QueryTitle)) (Get-BigramHash (Get-NormalizedText $DocTitle))
    $tag   = Get-Jaccard (Split-TagList $QueryTags) (Split-TagList $DocTags)
    $body  = Get-Jaccard (Get-BigramHash (Get-NormalizedText $QueryBody)) (Get-BigramHash (Get-NormalizedText $DocBody))
    $word  = Get-Jaccard (Get-WordHash (Get-NormalizedText $QueryBody)) (Get-WordHash (Get-NormalizedText $DocBody))

    return [Math]::Round(0.35 * $title + 0.25 * $tag + 0.25 * $body + 0.15 * $word, 4)
}
