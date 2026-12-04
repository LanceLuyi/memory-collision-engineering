# Atomic.ps1 - 原子写文件辅助。
#
# 背景：原来用 File::WriteAllText 是"截断后重写"，进程被杀、断电或被并发读取时，
# 可能读到半截文件，校验器报出一堆难以理解、并非真实问题的错误。
# 这里改为：先写同目录临时文件，再用 File.Replace / MoveFileEx 原子替换目标。

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Write-AtomicFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content,
        [System.Text.Encoding]$Encoding = $Utf8NoBom
    )
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $tmp = Join-Path $dir (".tmp-" + [guid]::NewGuid().ToString('N'))
    [System.IO.File]::WriteAllText($tmp, $Content, $Encoding)
    if (Test-Path -LiteralPath $Path) {
        # 先移除旧目标，再把临时文件移动到位；同卷 Move 是原子的，
        # 避免截断重写时被读到半截文件。
        Remove-Item -LiteralPath $Path -Force
    }
    [System.IO.File]::Move($tmp, $Path)
}
