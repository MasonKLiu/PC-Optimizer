#Requires -Version 5.1
<#
.SYNOPSIS
    模組 3：瀏覽器（Chrome / Edge）安全優化 (Optimize-Browser.ps1)
.DESCRIPTION
    嚴格遵守安全紅線：絕不刪除 Cookies、Login Data、書籤、歷史紀錄或擴充資料。
    支援個別選擇：
    - -CleanCache（僅清理 Cache / Code Cache / GPUCache / ShaderCache）
    - -EnableMemorySaver（透過官方 Policy 啟用 Chrome 記憶體節省器 / Edge 效率模式）
    - -DisableBackgroundMode（透過官方 Policy 關閉「關閉瀏覽器後繼續背景執行」）
    - -Target All|Chrome|Edge
#>
[CmdletBinding()]
param(
    [switch]$CleanCache,
    [switch]$EnableMemorySaver,
    [switch]$DisableBackgroundMode,
    [ValidateSet("All", "Chrome", "Edge")]
    [string]$Target = "All",
    [switch]$WhatIfMode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Common.ps1")

Write-Banner "模組 3：瀏覽器安全優化（Chrome / Edge）" "紅線保護：絕不刪除 Cookie、登入狀態、書籤與個人資料"

if (-not $CleanCache -and -not $EnableMemorySaver -and -not $DisableBackgroundMode) {
    Write-Warn "未指定項目。請選擇 -CleanCache、-EnableMemorySaver 或 -DisableBackgroundMode（可搭 -WhatIfMode）。"
    exit 0
}

$chromePolicy = "HKCU:\Software\Policies\Google\Chrome"
$edgePolicy   = "HKCU:\Software\Policies\Microsoft\Edge"

$policyBackup = @{}
foreach ($pPath in @($chromePolicy, $edgePolicy)) {
    $policyBackup[$pPath] = @{
        HighEfficiencyModeEnabled = Get-RegistryValueSafe -Path $pPath -Name "HighEfficiencyModeEnabled"
        EfficiencyModeEnabled     = Get-RegistryValueSafe -Path $pPath -Name "EfficiencyModeEnabled"
        BackgroundModeEnabled     = Get-RegistryValueSafe -Path $pPath -Name "BackgroundModeEnabled"
    }
}

# 收集安全快取路徑
$cacheDirs = New-Object System.Collections.Generic.List[string]
if ($CleanCache) {
    $roots = @()
    if ($Target -in @("All", "Chrome")) { $roots += (Join-Path $env:LOCALAPPDATA "Google\Chrome\User Data") }
    if ($Target -in @("All", "Edge"))   { $roots += (Join-Path $env:LOCALAPPDATA "Microsoft\Edge\User Data") }
    foreach ($r in $roots) {
        if (-not (Test-Path -LiteralPath $r)) { continue }
        foreach ($topSub in @("ShaderCache", "GrShaderCache")) {
            $p = Join-Path $r $topSub
            if ((Test-Path -LiteralPath $p) -and (Test-IsPathSafeToClean -Path $p)) { $cacheDirs.Add($p) }
        }
        $profiles = @(Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -eq "Default" -or $_.Name -match '^Profile \d+$' })
        foreach ($prof in $profiles) {
            foreach ($sub in @("Cache", "Code Cache", "GPUCache")) {
                $p = Join-Path $prof.FullName $sub
                if ((Test-Path -LiteralPath $p) -and (Test-IsPathSafeToClean -Path $p)) { $cacheDirs.Add($p) }
            }
        }
    }
}

if ($WhatIfMode) {
    if ($CleanCache) {
        Write-Info "[預覽] 將安全清理 $($cacheDirs.Count) 個瀏覽器快取目錄（僅 Cache/Code Cache/GPUCache，不動 Cookie/登入）"
        foreach ($d in $cacheDirs) { Write-Step "  -> $d" }
    }
    if ($EnableMemorySaver) {
        Write-Info "[預覽] 將透過使用者層級官方 Policy 啟用記憶體節省器 / 效率模式 ($Target)"
    }
    if ($DisableBackgroundMode) {
        Write-Info "[預覽] 將透過使用者層級官方 Policy 停用「關閉後繼續背景執行」($Target)"
    }
    Write-Ok "預覽完成，未寫入任何變更。"
    exit 0
}

if ($EnableMemorySaver -or $DisableBackgroundMode) {
    $null = New-OptimizerBackup -Module "Browser" -Description "瀏覽器 Policy 優化前自動備份 ($Target)" -Data @{
        Policies = $policyBackup
    } -RegistryKeys @($chromePolicy, $edgePolicy)
}

if ($EnableMemorySaver) {
    if ($Target -in @("All", "Chrome")) {
        Set-RegistryValueSafe -Path $chromePolicy -Name "HighEfficiencyModeEnabled" -Value 1 -Type DWord
        Write-Ok "已啟用 Chrome 記憶體節省器 (HighEfficiencyModeEnabled = 1)"
    }
    if ($Target -in @("All", "Edge")) {
        Set-RegistryValueSafe -Path $edgePolicy -Name "EfficiencyModeEnabled" -Value 1 -Type DWord
        Write-Ok "已啟用 Edge 效率模式 (EfficiencyModeEnabled = 1)"
    }
}

if ($DisableBackgroundMode) {
    if ($Target -in @("All", "Chrome")) {
        Set-RegistryValueSafe -Path $chromePolicy -Name "BackgroundModeEnabled" -Value 0 -Type DWord
        Write-Ok "已停用 Chrome 關閉後背景常駐 (BackgroundModeEnabled = 0)"
    }
    if ($Target -in @("All", "Edge")) {
        Set-RegistryValueSafe -Path $edgePolicy -Name "BackgroundModeEnabled" -Value 0 -Type DWord
        Write-Ok "已停用 Edge 關閉後背景常駐 (BackgroundModeEnabled = 0)"
    }
}

if ($CleanCache) {
    $freedBytes = [int64]0
    foreach ($dir in $cacheDirs) {
        if (-not (Test-IsPathSafeToClean -Path $dir)) {
            Write-Warn "安全紅線跳過非白名單目錄: $dir"
            continue
        }
        $files = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            try {
                $len = $f.Length
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                $freedBytes += $len
            } catch {
                # 瀏覽器正在鎖定的檔案會安全跳過
            }
        }
    }
    Write-Ok "瀏覽器安全快取清理完成，共釋放 $(Format-Bytes $freedBytes)（若瀏覽器開啟中，關閉後重跑可釋放更多）。"
}

Write-Info "提示：瀏覽器 Policy 變更於重新啟動瀏覽器後生效。"
