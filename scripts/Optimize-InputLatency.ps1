#Requires -Version 5.1
<#
.SYNOPSIS
    模組 4：輸入延遲與卡頓優化 (Optimize-InputLatency.ps1)
.DESCRIPTION
    支援個別選擇：
    - -DisableUsbSuspend（停用 USB 選擇性暫停，降低滑鼠/鍵盤微頓；筆電僅改插電 AC 模式以保護續航）
    - -DisableGameDvr（停用背景遊戲錄製與疊加層；若偵測為 AMD X3D 會自動保留 Game Bar 遊戲辨識核心）
    - -DisableMouseAccel（關閉滑鼠「增強指標精準度」以提升指標線性度）
    所有修改前皆會自動建立備份快照。
#>
[CmdletBinding()]
param(
    [switch]$DisableUsbSuspend,
    [switch]$DisableGameDvr,
    [switch]$DisableMouseAccel,
    [switch]$WhatIfMode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Common.ps1")

Write-Banner "模組 4：輸入延遲與卡頓安全優化" "自動適配桌機/筆電與 AMD X3D，修改前自動建立還原快照"

if (-not $DisableUsbSuspend -and -not $DisableGameDvr -and -not $DisableMouseAccel) {
    Write-Warn "未指定項目。請選擇 -DisableUsbSuspend、-DisableGameDvr 或 -DisableMouseAccel（可搭 -WhatIfMode）。"
    exit 0
}

$hw = Get-HardwareProfile
$SUB_USB = "2a737441-1930-4402-8d77-b2bebba308a3"
$SET_USB = "48e6b7a6-50f5-4782-a5d4-53bb8f07e226"

$gameDvrReg = "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR"
$gameCfgReg = "HKCU:\System\GameConfigStore"
$mouseReg   = "HKCU:\Control Panel\Mouse"

# 讀取目前設定作為備份
$origUsbAc = 1; $origUsbDc = 1
try {
    $q = (& powercfg /query SCHEME_CURRENT $SUB_USB $SET_USB 2>$null) -join "`n"
    if ($q -match '(?:Current AC Power Setting Index|目前的 AC 電源設定索引):\s*0x([0-9a-fA-F]+)') { $origUsbAc = [Convert]::ToInt32($matches[1], 16) }
    if ($q -match '(?:Current DC Power Setting Index|目前的 DC 電源設定索引):\s*0x([0-9a-fA-F]+)') { $origUsbDc = [Convert]::ToInt32($matches[1], 16) }
} catch {}

$backupData = @{
    OrigUsbAc             = $origUsbAc
    OrigUsbDc             = $origUsbDc
    AppCaptureEnabled     = Get-RegistryValueSafe -Path $gameDvrReg -Name "AppCaptureEnabled"
    GameDVR_Enabled       = Get-RegistryValueSafe -Path $gameCfgReg -Name "GameDVR_Enabled"
    MouseSpeed            = Get-RegistryValueSafe -Path $mouseReg -Name "MouseSpeed"
    MouseThreshold1       = Get-RegistryValueSafe -Path $mouseReg -Name "MouseThreshold1"
    MouseThreshold2       = Get-RegistryValueSafe -Path $mouseReg -Name "MouseThreshold2"
}

if ($WhatIfMode) {
    if ($DisableUsbSuspend) {
        if ($hw.DeviceType -eq "Laptop") {
            Write-Info "[預覽] 筆電模式：僅停用插電 (AC) 時的 USB 選擇性暫停，保留電池 (DC) 省電。"
        } else {
            Write-Info "[預覽] 桌機模式：停用 USB 選擇性暫停 (AC & DC -> 0)。"
        }
    }
    if ($DisableGameDvr) {
        if ($hw.IsAmdX3D) {
            Write-Info "[預覽] AMD X3D 保護：僅停用背景錄影 (AppCaptureEnabled=0)，保留 Xbox Game Bar 服務供 3D V-Cache 調度使用。"
        } else {
            Write-Info "[預覽] 將停用 Xbox Game DVR 背景錄影與疊加層 (AppCaptureEnabled=0, GameDVR_Enabled=0)。"
        }
    }
    if ($DisableMouseAccel) {
        Write-Info "[預覽] 將關閉滑鼠「增強指標精準度」(MouseSpeed=0, Threshold1=0, Threshold2=0)。"
    }
    Write-Ok "預覽完成，未寫入任何變更。"
    exit 0
}

$null = New-OptimizerBackup -Module "InputLatency" -Description "輸入與卡頓優化前自動備份" `
    -Data $backupData -RegistryKeys @($gameDvrReg, $gameCfgReg, $mouseReg)

if ($DisableUsbSuspend) {
    $null = & powercfg /setacvalueindex SCHEME_CURRENT $SUB_USB $SET_USB 0 2>$null
    if ($hw.DeviceType -ne "Laptop") {
        $null = & powercfg /setdcvalueindex SCHEME_CURRENT $SUB_USB $SET_USB 0 2>$null
    }
    $null = & powercfg /setactive SCHEME_CURRENT 2>$null
    Write-Ok "已停用 USB 選擇性暫停（機型適配: $($hw.DeviceType)）。"
}

if ($DisableGameDvr) {
    Set-RegistryValueSafe -Path $gameDvrReg -Name "AppCaptureEnabled" -Value 0 -Type DWord
    if (-not $hw.IsAmdX3D) {
        Set-RegistryValueSafe -Path $gameCfgReg -Name "GameDVR_Enabled" -Value 0 -Type DWord
        Write-Ok "已停用 Xbox Game DVR 背景錄影與疊加層。"
    } else {
        Write-Ok "已停用背景錄影 (AppCaptureEnabled=0)，並依 AMD X3D 規則保留 Game Bar 調度相容性。"
    }
}

if ($DisableMouseAccel) {
    Set-RegistryValueSafe -Path $mouseReg -Name "MouseSpeed" -Value "0" -Type String
    Set-RegistryValueSafe -Path $mouseReg -Name "MouseThreshold1" -Value "0" -Type String
    Set-RegistryValueSafe -Path $mouseReg -Name "MouseThreshold2" -Value "0" -Type String
    Write-Ok "已關閉滑鼠增強指標精準度（重新登入後完整生效）。"
}
