#Requires -Version 5.1
<#
.SYNOPSIS
    PC-Optimizer 互動式總控台 (PCOptimizer.ps1)
.DESCRIPTION
    提供一鍵純唯讀 6 維度診斷、6 組可個別選擇之安全優化模組、前後實測對比與備份還原選單。
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

$rootDir   = $PSScriptRoot
$scriptDir = Join-Path $rootDir "scripts"
. (Join-Path $rootDir "lib\Common.ps1")

function Ask-PreviewMode {
    $ans = Read-Host "要先以「唯讀預覽 (-WhatIfMode)」查看變更內容嗎？[Y/n] (預設 Y)"
    return ($ans -notmatch '^[Nn]$')
}

$hw = Get-HardwareProfile

while ($true) {
    Write-Banner "PC-Optimizer — Windows 6 維度安全診斷與模組化優化工具箱" `
        "機型: $($hw.DeviceType) | CPU: $($hw.CpuName) | 管理員: $(Test-IsAdministrator)"
    Write-Host "  [1] 第一階段：純唯讀 6 維度全面診斷 + 產出 HTML/MD/JSON 報告" -ForegroundColor Green
    Write-Host "  [2] 模組 1：硬體與電源計畫安全適配（區分桌機/筆電/AMD X3D）" -ForegroundColor White
    Write-Host "  [3] 模組 2：網路環境優化（個別選 DNS / TCP / 網卡 + 斷網自動回滾）" -ForegroundColor White
    Write-Host "  [4] 模組 3：瀏覽器安全優化（Chrome/Edge 快取 / 記憶體節省 / 背景）" -ForegroundColor White
    Write-Host "  [5] 模組 4：輸入延遲與卡頓優化（USB 省電 / Game DVR / 滑鼠加速）" -ForegroundColor White
    Write-Host "  [6] 模組 5：開機啟動項安全管理（逐項挑選停用，可完整還原）" -ForegroundColor White
    Write-Host "  [7] 模組 6：儲存與記憶體清理（安全暫存 / WU 快取 / 休眠檔）" -ForegroundColor White
    Write-Host "  [8] 優化前後實測數值對比（比較最近兩次報告）" -ForegroundColor Cyan
    Write-Host "  [9] 備份快照管理與一鍵還原" -ForegroundColor Yellow
    Write-Host "  [0] 離開" -ForegroundColor DarkGray
    Write-Host ""

    $choice = Read-Host "請輸入功能編號"
    switch ($choice) {
        "1" {
            $q = Read-Host "執行 [1] 完整診斷(含負載延遲測試) 或 [2] 快速診斷？(預設 1)"
            if ($q -eq "2") {
                & (Join-Path $scriptDir "Diagnose-System.ps1") -Quick -OpenReport
            } else {
                & (Join-Path $scriptDir "Diagnose-System.ps1") -OpenReport
            }
        }
        "2" {
            $preview = Ask-PreviewMode
            & (Join-Path $scriptDir "Optimize-SystemPower.ps1") -AutoAdapt -WhatIfMode:$preview
        }
        "3" {
            Write-Host "  可個別選擇網路項目（多個以逗號分隔，例如 1,2）：" -ForegroundColor Cyan
            Write-Host "    1 = 切換 DNS (1.1.1.1) | 2 = TCP/IP 調校 | 3 = 網卡節能關閉"
            $sel = Read-Host "  請選擇"
            $argsMap = @{}
            if ($sel -match '1') {
                $dns = Read-Host "  請輸入目標 DNS（如 1.1.1.1 / 8.8.8.8 / 9.9.9.9 / DHCP，預設 1.1.1.1）"
                if ([string]::IsNullOrWhiteSpace($dns)) { $dns = "1.1.1.1" }
                $argsMap["SetDns"] = $dns
            }
            if ($sel -match '2') { $argsMap["TuneTcp"] = $true }
            if ($sel -match '3') { $argsMap["TuneAdapter"] = $true }
            $argsMap["WhatIfMode"] = (Ask-PreviewMode)
            & (Join-Path $scriptDir "Optimize-Network.ps1") @argsMap
        }
        "4" {
            Write-Host "  可個別選擇瀏覽器項目（多個以逗號分隔，例如 1,2,3）：" -ForegroundColor Cyan
            Write-Host "    1 = 清理安全快取(不動Cookie) | 2 = 啟用記憶體節省器 | 3 = 關閉背景常駐"
            $sel = Read-Host "  請選擇"
            $argsMap = @{}
            if ($sel -match '1') { $argsMap["CleanCache"] = $true }
            if ($sel -match '2') { $argsMap["EnableMemorySaver"] = $true }
            if ($sel -match '3') { $argsMap["DisableBackgroundMode"] = $true }
            $argsMap["WhatIfMode"] = (Ask-PreviewMode)
            & (Join-Path $scriptDir "Optimize-Browser.ps1") @argsMap
        }
        "5" {
            Write-Host "  可個別選擇輸入與卡頓項目（多個以逗號分隔）：" -ForegroundColor Cyan
            Write-Host "    1 = 停用 USB 選擇性暫停 | 2 = 停用背景遊戲錄製 | 3 = 關閉滑鼠加速"
            $sel = Read-Host "  請選擇"
            $argsMap = @{}
            if ($sel -match '1') { $argsMap["DisableUsbSuspend"] = $true }
            if ($sel -match '2') { $argsMap["DisableGameDvr"] = $true }
            if ($sel -match '3') { $argsMap["DisableMouseAccel"] = $true }
            $argsMap["WhatIfMode"] = (Ask-PreviewMode)
            & (Join-Path $scriptDir "Optimize-InputLatency.ps1") @argsMap
        }
        "6" {
            $preview = Ask-PreviewMode
            & (Join-Path $scriptDir "Optimize-Startup.ps1") -Interactive -WhatIfMode:$preview
        }
        "7" {
            Write-Host "  可個別選擇儲存清理項目（多個以逗號分隔）：" -ForegroundColor Cyan
            Write-Host "    1 = 清理安全暫存檔 | 2 = 清理 Windows Update 下載快取 | 3 = 停用休眠(僅桌機)"
            $sel = Read-Host "  請選擇"
            $argsMap = @{}
            if ($sel -match '1') { $argsMap["CleanTemp"] = $true }
            if ($sel -match '2') { $argsMap["CleanWindowsUpdateCache"] = $true }
            if ($sel -match '3') { $argsMap["DisableHibernation"] = $true }
            $argsMap["WhatIfMode"] = (Ask-PreviewMode)
            & (Join-Path $scriptDir "Optimize-Storage.ps1") @argsMap
        }
        "8" {
            & (Join-Path $scriptDir "Compare-Reports.ps1")
        }
        "9" {
            & (Join-Path $scriptDir "Restore-Backup.ps1")
        }
        "0" {
            Write-Host "再見！" -ForegroundColor Cyan
            break
        }
        default {
            Write-Warn "無效的選項，請重新輸入。"
        }
    }
    Write-Host ""
    $null = Read-Host "按 Enter 返回主選單"
}
