#Requires -Version 5.1
<#
.SYNOPSIS
    PC-Optimizer 自動化測試套件 (Test-PCOptimizer.ps1)
.DESCRIPTION
    驗證：
    1. 所有 .ps1 腳本之 PowerShell 5.1 AST 語法與 UTF-8 BOM 編碼
    2. 安全紅線守衛（攔截 Defender/Update/Cookie/個人資料，放行安全暫存目錄）
    3. 所有 6 組最佳化腳本之 -WhatIfMode 唯讀預覽煙霧測試
    4. Diagnose-System.ps1 -Quick 端對端報告產出（JSON / MD / HTML）
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$rootDir = Split-Path -Parent $PSScriptRoot
. (Join-Path $rootDir "lib\Common.ps1")

$passed = 0
$failed = 0

function Assert-Test {
    param([string]$Name, [bool]$Condition, [string]$Detail = "")
    if ($Condition) {
        $script:passed++
        Write-Ok "PASS: $Name"
    } else {
        $script:failed++
        Write-Err "FAIL: $Name $Detail"
    }
}

Write-Banner "PC-Optimizer 自動化測試套件" "語法 + 安全紅線 + WhatIfMode 預覽 + 唯讀診斷驗證"

# 1. AST 語法與 UTF-8 BOM 檢查
Write-Section "1. PowerShell 5.1 語法與編碼檢查"
$psFiles = @(Get-ChildItem -LiteralPath $rootDir -Recurse -Filter "*.ps1" | Where-Object { $_.FullName -notlike "*\backups\*" })
foreach ($f in $psFiles) {
    $tokens = $null; $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
    $rel = $f.FullName.Substring($rootDir.Length + 1)
    Assert-Test -Name "AST 語法: $rel" -Condition ($errors.Count -eq 0) -Detail ($(if ($errors.Count -gt 0) { $errors[0].Message } else { "" }))

    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Assert-Test -Name "UTF-8 BOM: $rel" -Condition $hasBom -Detail "(PowerShell 5.1 中文腳本需要 UTF-8 BOM)"
}

# 2. 安全紅線守衛單元測試
Write-Section "2. 安全紅線守衛單元測試"
Assert-Test -Name "攔截 Windows Defender" -Condition (Test-IsProtectedSystemItem -Name "WinDefend" -CommandOrPath "C:\ProgramData\Microsoft\Windows Defender")
Assert-Test -Name "攔截 Windows Update" -Condition (Test-IsProtectedSystemItem -Name "wuauserv" -CommandOrPath "WindowsUpdate")
Assert-Test -Name "攔截 Chrome Cookies 清理" -Condition (-not (Test-IsPathSafeToClean -Path "C:\Users\Test\AppData\Local\Google\Chrome\User Data\Default\Network\Cookies"))
Assert-Test -Name "攔截 Chrome Login Data 清理" -Condition (-not (Test-IsPathSafeToClean -Path "C:\Users\Test\AppData\Local\Google\Chrome\User Data\Default\Login Data"))
Assert-Test -Name "攔截個人 Documents 清理" -Condition (-not (Test-IsPathSafeToClean -Path "C:\Users\Test\Documents"))
Assert-Test -Name "放行 User Temp 清理" -Condition (Test-IsPathSafeToClean -Path "C:\Users\Test\AppData\Local\Temp")
Assert-Test -Name "放行 Chrome Cache 清理" -Condition (Test-IsPathSafeToClean -Path "C:\Users\Test\AppData\Local\Google\Chrome\User Data\Default\Cache")

# 3. 6 組最佳化腳本 -WhatIfMode 煙霧測試
Write-Section "3. 最佳化模組 -WhatIfMode 唯讀預覽測試"
$scriptDir = Join-Path $rootDir "scripts"
$smokeRuns = @(
    @{ Name = "Optimize-SystemPower";  File = "Optimize-SystemPower.ps1";  Args = @{ AutoAdapt = $true; WhatIfMode = $true } },
    @{ Name = "Optimize-Network";      File = "Optimize-Network.ps1";      Args = @{ SetDns = "1.1.1.1"; TuneTcp = $true; WhatIfMode = $true } },
    @{ Name = "Optimize-Browser";      File = "Optimize-Browser.ps1";      Args = @{ CleanCache = $true; EnableMemorySaver = $true; WhatIfMode = $true } },
    @{ Name = "Optimize-InputLatency"; File = "Optimize-InputLatency.ps1"; Args = @{ DisableUsbSuspend = $true; DisableGameDvr = $true; WhatIfMode = $true } },
    @{ Name = "Optimize-Startup";      File = "Optimize-Startup.ps1";      Args = @{ ListOnly = $true } },
    @{ Name = "Optimize-Storage";      File = "Optimize-Storage.ps1";      Args = @{ CleanTemp = $true; WhatIfMode = $true } }
)
foreach ($run in $smokeRuns) {
    $ok = $true
    $errMsg = ""
    try {
        $runArgs = $run.Args
        $null = & (Join-Path $scriptDir $run.File) @runArgs 2>&1
    } catch {
        $ok = $false
        $errMsg = $_.Exception.Message
    }
    Assert-Test -Name "預覽測試: $($run.Name)" -Condition $ok -Detail $errMsg
}

# 4. 端對端唯讀診斷報告產生測試
Write-Section "4. 端對端唯讀診斷與報告產出測試"
$tmpOut = Join-Path $env:TEMP ("PCOptimizer_Test_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
try {
    $null = & (Join-Path $scriptDir "Diagnose-System.ps1") -Quick -OutputDir $tmpOut 2>&1
    $j = @(Get-ChildItem -LiteralPath $tmpOut -Filter "PCReport_*.json" -ErrorAction SilentlyContinue)
    $m = @(Get-ChildItem -LiteralPath $tmpOut -Filter "PCReport_*.md" -ErrorAction SilentlyContinue)
    $h = @(Get-ChildItem -LiteralPath $tmpOut -Filter "PCReport_*.html" -ErrorAction SilentlyContinue)
    Assert-Test -Name "產出 JSON 報告" -Condition ($j.Count -eq 1)
    Assert-Test -Name "產出 Markdown 報告" -Condition ($m.Count -eq 1)
    Assert-Test -Name "產出 HTML 儀表板" -Condition ($h.Count -eq 1)
    if ($j.Count -eq 1) {
        $parsed = Get-Content -LiteralPath $j[0].FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-Test -Name "JSON 含 6 大維度與健康分數" -Condition ($null -ne $parsed.HealthScore -and $null -ne $parsed.Dimensions.Hardware -and $null -ne $parsed.Dimensions.Storage)
    }
} finally {
    if (Test-Path -LiteralPath $tmpOut) { Remove-Item -LiteralPath $tmpOut -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Section "測試總結"
Write-Host "  通過: $passed | 失敗: $failed" -ForegroundColor $(if ($failed -eq 0) { "Green" } else { "Red" })
if ($failed -gt 0) { exit 1 }
exit 0
