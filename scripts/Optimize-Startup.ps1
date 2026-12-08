#Requires -Version 5.1
<#
.SYNOPSIS
    模組 5：開機啟動項安全管理 (Optimize-Startup.ps1)
.DESCRIPTION
    盤點目前使用者的開機啟動項並依「保留 / 需確認 / 建議停用」分類。
    - 嚴格遵守安全紅線：禁止停用受保護的系統/安全項目
    - 支援 -ListOnly 唯讀檢視、-Interactive 逐項勾選編號停用、或 -DisableNames 指定名稱
    - 所有停用項目皆完整備份原 Registry 路徑與數值，可透過 Restore-Backup.ps1 100% 還原。
#>
[CmdletBinding()]
param(
    [switch]$ListOnly,
    [switch]$Interactive,
    [string[]]$DisableNames = @(),
    [switch]$WhatIfMode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Common.ps1")

Write-Banner "模組 5：開機啟動項安全管理" "支援逐項挑選停用；安全紅線鎖定系統與防毒項目，隨時可還原"

$regLocations = @(
    @{ Scope = "HKCU";   Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" },
    @{ Scope = "HKLM";   Path = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run" },
    @{ Scope = "HKLM32"; Path = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run" }
)
$suggestDisableRegex = 'Adobe|Creative Cloud|Spotify|Steam|EpicGames|Discord|Teams|Skype|OneDrive|CCleaner|iTunes|QuickTime|Cortana|WebHelper|Updater|UpdateCheck|EdgeUpdate'
$keepRegex = 'SecurityHealth|Windows Defender|Realtek|RtkAud|Intel|AMD|NVIDIA|Synaptics|Touchpad|Bluetooth|IME|InputMethod'

$allItems = New-Object System.Collections.Generic.List[object]
$idx = 0
foreach ($loc in $regLocations) {
    if (-not (Test-Path -LiteralPath $loc.Path)) { continue }
    $props = Get-ItemProperty -LiteralPath $loc.Path -ErrorAction SilentlyContinue
    if (-not $props) { continue }
    foreach ($p in $props.PSObject.Properties) {
        if ($p.Name -match '^PS(Path|ParentPath|ChildName|Drive|Provider)$') { continue }
        $idx++
        $cmd = [string]$p.Value
        $isProtected = (Test-IsProtectedSystemItem -Name $p.Name -CommandOrPath $cmd)
        $cat = "需確認"
        if ($isProtected -or ("$($p.Name) $cmd" -match $keepRegex)) { $cat = "保留" }
        elseif ("$($p.Name) $cmd" -match $suggestDisableRegex) { $cat = "建議停用" }
        $allItems.Add([PSCustomObject]@{
            Index       = $idx
            Name        = $p.Name
            Scope       = $loc.Scope
            RegPath     = $loc.Path
            Command     = $cmd
            Category    = $cat
            IsProtected = $isProtected
        })
    }
}

if ($allItems.Count -eq 0) {
    Write-Ok "目前未偵測到 Registry 開機啟動項。"
    exit 0
}

Write-Host ""
Write-Host ("{0,-4} {1,-8} {2,-8} {3,-26} {4}" -f "編號", "分類", "範圍", "項目名稱", "指令") -ForegroundColor Cyan
Write-Host ("-" * 92) -ForegroundColor DarkGray
foreach ($it in $allItems) {
    $color = switch ($it.Category) {
        "保留"     { "DarkGray" }
        "建議停用" { "Yellow" }
        default    { "White" }
    }
    $shortCmd = if ($it.Command.Length -gt 42) { $it.Command.Substring(0, 39) + "..." } else { $it.Command }
    Write-Host ("{0,-4} {1,-8} {2,-8} {3,-26} {4}" -f $it.Index, $it.Category, $it.Scope, $it.Name, $shortCmd) -ForegroundColor $color
}

if ($ListOnly -or (-not $Interactive -and $DisableNames.Count -eq 0)) {
    Write-Info "目前為檢視模式。加上 -Interactive 可逐項挑選停用，或使用 -DisableNames '名稱1','名稱2'。"
    exit 0
}

$targets = New-Object System.Collections.Generic.List[object]
if ($Interactive) {
    Write-Host ""
    $inputStr = Read-Host "請輸入要停用的編號（多個請以逗號分隔，例如 2,5；直接按 Enter 取消）"
    if ([string]::IsNullOrWhiteSpace($inputStr)) {
        Write-Info "已取消操作。"
        exit 0
    }
    foreach ($tok in ($inputStr -split ',')) {
        $num = 0
        if ([int]::TryParse($tok.Trim(), [ref]$num)) {
            $hit = $allItems | Where-Object { $_.Index -eq $num } | Select-Object -First 1
            if ($hit) { $targets.Add($hit) }
        }
    }
} else {
    foreach ($n in $DisableNames) {
        $hits = @($allItems | Where-Object { $_.Name -ieq $n })
        foreach ($h in $hits) { $targets.Add($h) }
    }
}

# 安全紅線過濾
$safeTargets = @($targets | Where-Object {
    if ($_.IsProtected) {
        Write-Warn "安全紅線攔截：禁止停用受保護的系統/安全項目 '$($_.Name)'。"
        return $false
    }
    return $true
})

if ($safeTargets.Count -eq 0) {
    Write-Warn "沒有可停用的項目。"
    exit 0
}

if ($WhatIfMode) {
    foreach ($t in $safeTargets) {
        Write-Info "[預覽] 將停用開機項: [$($t.Scope)] $($t.Name) ($($t.Command))"
    }
    Write-Ok "預覽完成，未寫入任何變更。"
    exit 0
}

$needsAdmin = (@($safeTargets | Where-Object { $_.Scope -like "HKLM*" }).Count -gt 0)
if ($needsAdmin -and -not (Assert-Administrator -ActionName "停用本機層級 (HKLM) 開機啟動項")) { exit 1 }

$backupItems = @($safeTargets | ForEach-Object {
    @{ Name = $_.Name; RegPath = $_.RegPath; Command = $_.Command }
})
$regPathsToExport = @($safeTargets | Select-Object -ExpandProperty RegPath -Unique)
$null = New-OptimizerBackup -Module "Startup" -Description "停用 $($safeTargets.Count) 項開機啟動項前備份" `
    -Data @{ DisabledStartupItems = $backupItems } -RegistryKeys $regPathsToExport

foreach ($t in $safeTargets) {
    Remove-RegistryValueSafe -Path $t.RegPath -Name $t.Name
    Write-Ok "已停用開機項: [$($t.Scope)] $($t.Name)"
}
Write-Info "如需恢復任一項目，請執行 Restore-Backup.ps1 選擇剛建立的 Startup 快照。"
