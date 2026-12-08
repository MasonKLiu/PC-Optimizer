#Requires -Version 5.1
<#
.SYNOPSIS
    模組 1：硬體與電源計畫安全適配 (Optimize-SystemPower.ps1)
.DESCRIPTION
    自動偵測桌上型電腦 / 筆記型電腦與 AMD X3D 處理器，套用最安全的電源計畫：
    - AMD X3D：強制建議並切換至「平衡」，確保 3D V-Cache 核心調度正常
    - 筆記型電腦：維持「平衡」以兼顧效能與續航
    - 一般桌上型電腦：可切換至「高效能」
    支援 -WhatIfMode 預覽與修改前自動備份。
#>
[CmdletBinding()]
param(
    [switch]$AutoAdapt,
    [ValidateSet("", "Balanced", "HighPerformance")]
    [string]$Plan = "",
    [switch]$WhatIfMode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Common.ps1")

Write-Banner "模組 1：硬體與電源計畫安全適配" "自動區分桌機 / 筆電 / AMD X3D，修改前自動建立還原快照"

$hw = Get-HardwareProfile
Write-Info "機型: $($hw.DeviceType) | CPU: $($hw.CpuName)"
foreach ($n in $hw.AdaptationNotes) { Write-Info $n }

$GUID_BALANCED = "381b4222-f694-41f0-9685-ff5bb260df2e"
$GUID_HIGHPERF = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"

$currentGuid = ""
$currentName = "未知"
$line = (& powercfg /getactivescheme 2>$null) -join " "
if ($line -match '([0-9a-fA-F-]{36})\s*\((.+?)\)') {
    $currentGuid = $matches[1]
    $currentName = $matches[2]
}
Write-Step "目前電源計畫: $currentName ($currentGuid)"

if (-not $AutoAdapt -and [string]::IsNullOrWhiteSpace($Plan)) {
    $AutoAdapt = $true
}

$targetGuid = $GUID_BALANCED
$targetLabel = "平衡 (Balanced)"

if ($Plan -eq "HighPerformance") {
    if ($hw.IsAmdX3D) {
        Write-Warn "偵測到 AMD X3D 處理器：官方不建議套用高效能計畫，已自動降級為「平衡」以保護 3D V-Cache 調度。"
        $targetGuid = $GUID_BALANCED
        $targetLabel = "平衡 (Balanced - AMD X3D 安全保護)"
    } elseif ($hw.DeviceType -eq "Laptop") {
        Write-Warn "偵測為筆記型電腦：切換為高效能將增加發熱與耗電（僅插電時建議）。"
        $targetGuid = $GUID_HIGHPERF
        $targetLabel = "高效能 (High Performance)"
    } else {
        $targetGuid = $GUID_HIGHPERF
        $targetLabel = "高效能 (High Performance)"
    }
} elseif ($Plan -eq "Balanced") {
    $targetGuid = $GUID_BALANCED
    $targetLabel = "平衡 (Balanced)"
} else {
    # AutoAdapt
    if ($hw.IsAmdX3D -or $hw.DeviceType -eq "Laptop") {
        $targetGuid = $GUID_BALANCED
        $targetLabel = "平衡 (Balanced)"
    } else {
        $targetGuid = $GUID_HIGHPERF
        $targetLabel = "高效能 (High Performance)"
    }
}

if ($currentGuid -eq $targetGuid) {
    Write-Ok "目前已經是最適合此硬體的電源計畫：$targetLabel，無須變更。"
    exit 0
}

if ($WhatIfMode) {
    Write-Info "[預覽] 將切換電源計畫：$currentName ($currentGuid) -> $targetLabel ($targetGuid)"
    exit 0
}

if (-not (Assert-Administrator -ActionName "切換系統電源計畫")) { exit 1 }

$null = New-OptimizerBackup -Module "SystemPower" -Description "電源計畫切換前備份 ($currentName)" -Data @{
    PreviousPowerPlanGuid = $currentGuid
    PreviousPowerPlanName = $currentName
}

# 確保目標計畫存在（部分現代待機系統可能隱藏高效能）
$listOut = (& powercfg /list 2>$null) -join "`n"
if ($listOut -notmatch [regex]::Escape($targetGuid)) {
    $null = & powercfg /duplicatescheme $targetGuid 2>$null
}

$null = & powercfg /setactive $targetGuid 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Ok "已成功套用電源計畫：$targetLabel"
} else {
    Write-Warn "系統不支援直接啟用 $targetLabel（常見於 Modern Standby 裝置），已保留原設定。"
}
