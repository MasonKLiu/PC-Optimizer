#Requires -Version 5.1
<#
.SYNOPSIS
    模組 6：儲存空間與記憶體安全優化 (Optimize-Storage.ps1)
.DESCRIPTION
    嚴格遵守安全紅線：透過 Test-IsPathSafeToClean 白名單驗證，僅清理安全暫存與快取目錄，
    絕不刪除個人資料夾、文件、下載或瀏覽器登入態/Cookie。
    支援個別選擇：
    - -CleanTemp（使用者 Temp + Windows Temp + DirectX 著色器快取）
    - -CleanWindowsUpdateCache（清理已下載的 Windows Update 暫存檔，不關閉 Windows Update）
    - -DisableHibernation（僅桌機建議，釋放 C:\hiberfil.sys；筆電預設攔截除非明確加 -Force）
#>
[CmdletBinding()]
param(
    [switch]$CleanTemp,
    [switch]$CleanWindowsUpdateCache,
    [switch]$DisableHibernation,
    [switch]$Force,
    [switch]$WhatIfMode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Common.ps1")

Write-Banner "模組 6：儲存空間與記憶體安全優化" "紅線鎖定：嚴禁刪除個人資料與登入態，絕不關閉 Windows Update"

if (-not $CleanTemp -and -not $CleanWindowsUpdateCache -and -not $DisableHibernation) {
    Write-Warn "未指定項目。請選擇 -CleanTemp、-CleanWindowsUpdateCache 或 -DisableHibernation（可搭 -WhatIfMode）。"
    exit 0
}

$hw = Get-HardwareProfile
$dirsToClean = New-Object System.Collections.Generic.List[string]

if ($CleanTemp) {
    foreach ($p in @($env:TEMP, "C:\Windows\Temp", (Join-Path $env:LOCALAPPDATA "D3DSCache"))) {
        if ((Test-Path -LiteralPath $p) -and (Test-IsPathSafeToClean -Path $p)) {
            $dirsToClean.Add($p)
        }
    }
}
if ($CleanWindowsUpdateCache) {
    $wuPath = "C:\Windows\SoftwareDistribution\Download"
    if ((Test-Path -LiteralPath $wuPath) -and (Test-IsPathSafeToClean -Path $wuPath)) {
        $dirsToClean.Add($wuPath)
    }
}

$hiberExists = Test-Path -LiteralPath "C:\hiberfil.sys"

if ($WhatIfMode) {
    foreach ($d in $dirsToClean) {
        Write-Info "[預覽] 將安全清理暫存目錄內容: $d"
    }
    if ($DisableHibernation) {
        if ($hw.DeviceType -eq "Laptop" -and -not $Force) {
            Write-Warn "[預覽] 偵測為筆電：預設保護休眠功能（不建議停用）；若堅持停用請加 -Force。"
        } else {
            Write-Info "[預覽] 將停用系統休眠 (powercfg /hibernate off)，釋放 C:\hiberfil.sys。"
        }
    }
    Write-Ok "預覽完成，未寫入任何變更。"
    exit 0
}

if ($DisableHibernation) {
    if ($hw.DeviceType -eq "Laptop" -and -not $Force) {
        Write-Warn "偵測為筆記型電腦：為避免合蓋休眠異常與電量流失，已略過停用休眠（如需強制請加 -Force）。"
    } else {
        if (-not (Assert-Administrator -ActionName "停用系統休眠")) { exit 1 }
        $null = New-OptimizerBackup -Module "Storage" -Description "停用系統休眠前自動備份" -Data @{
            WasHibernationEnabled = $hiberExists
        }
        $null = & powercfg /hibernate off 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Ok "已停用系統休眠（可透過 Restore-Backup.ps1 或 powercfg /hibernate on 隨時恢復）。"
        }
    }
}

if ($dirsToClean.Count -gt 0) {
    $freedTotal = [int64]0
    foreach ($dir in $dirsToClean) {
        if (-not (Test-IsPathSafeToClean -Path $dir)) {
            Write-Warn "安全紅線攔截非白名單路徑: $dir"
            continue
        }
        Write-Step "清理安全暫存目錄: $dir ..."
        $files = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            try {
                $len = $f.Length
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                $freedTotal += $len
            } catch {
                # 正在使用中的暫存檔會安全跳過
            }
        }
    }
    Write-Ok "安全暫存清理完成，共釋放 $(Format-Bytes $freedTotal)（正在使用中之檔案已安全跳過）。"
}
