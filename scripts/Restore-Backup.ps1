#Requires -Version 5.1
<#
.SYNOPSIS
    安全備份還原工具 (Restore-Backup.ps1)
.DESCRIPTION
    列出並還原 PC-Optimizer 在每次優化前自動建立的快照備份（支援全模組精準還原）：
    SystemPower / Network / Browser / InputLatency / Startup / Storage。
#>
[CmdletBinding()]
param(
    [switch]$List,
    [string]$BackupId = "",
    [switch]$Latest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Common.ps1")

Write-Banner "PC-Optimizer — 安全備份與一鍵還原" "支援任一時間點快照精準還原"

$backups = @(Get-OptimizerBackups)
if ($backups.Count -eq 0) {
    Write-Warn "目前 backups/ 目錄內尚無任何備份快照。"
    exit 0
}

if ($List) {
    Write-Host ""
    Write-Host ("{0,-4} {1,-28} {2,-14} {3}" -f "編號", "BackupId", "模組", "說明") -ForegroundColor Cyan
    Write-Host ("-" * 88) -ForegroundColor DarkGray
    for ($i = 0; $i -lt $backups.Count; $i++) {
        $b = $backups[$i]
        Write-Host ("{0,-4} {1,-28} {2,-14} {3}" -f ($i + 1), $b.BackupId, $b.Module, $b.Description)
    }
    exit 0
}

$target = $null
if ($Latest) {
    $target = $backups[0]
} elseif (-not [string]::IsNullOrWhiteSpace($BackupId)) {
    $target = $backups | Where-Object { $_.BackupId -eq $BackupId } | Select-Object -First 1
    if (-not $target) {
        Write-Err "找不到指定備份快照: $BackupId"
        exit 1
    }
} else {
    Write-Host ""
    for ($i = 0; $i -lt $backups.Count; $i++) {
        $b = $backups[$i]
        Write-Host ("  [{0}] {1} | {2} — {3}" -f ($i + 1), $b.BackupId, $b.Module, $b.Description)
    }
    Write-Host ""
    $pick = Read-Host "請輸入要還原的快照編號（直接按 Enter 取消）"
    $num = 0
    if (-not [int]::TryParse($pick, [ref]$num) -or $num -lt 1 -or $num -gt $backups.Count) {
        Write-Info "已取消還原。"
        exit 0
    }
    $target = $backups[$num - 1]
}

$snap = $target.Snapshot
$data = $snap.Data
Write-Section "開始還原快照: $($target.BackupId) (模組: $($target.Module))"

switch ($target.Module) {
    "SystemPower" {
        if ($data.PreviousPowerPlanGuid) {
            $null = & powercfg /setactive $data.PreviousPowerPlanGuid 2>$null
            Write-Ok "已還原電源計畫為: $($data.PreviousPowerPlanName) ($($data.PreviousPowerPlanGuid))"
        }
    }
    "Network" {
        if (-not (Assert-Administrator -ActionName "還原網路設定")) { exit 1 }
        $ifIdx = $data.InterfaceIndex
        $ifName = $data.InterfaceName
        if ($ifIdx) {
            $origDns = @($data.OriginalDns)
            if ($origDns.Count -gt 0) {
                Set-DnsClientServerAddress -InterfaceIndex $ifIdx -ServerAddresses $origDns -ErrorAction SilentlyContinue
                Write-Ok "已還原 DNS: $($origDns -join ', ')"
            } else {
                Set-DnsClientServerAddress -InterfaceIndex $ifIdx -ResetServerAddresses -ErrorAction SilentlyContinue
                Write-Ok "已還原 DNS 為 DHCP 自動取得"
            }
            $null = & ipconfig /flushdns 2>$null
        }
        $mmReg = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"
        if ($null -eq $data.OriginalThrottleIndex) {
            Remove-RegistryValueSafe -Path $mmReg -Name "NetworkThrottlingIndex"
        } else {
            Set-RegistryValueSafe -Path $mmReg -Name "NetworkThrottlingIndex" -Value ([uint32]$data.OriginalThrottleIndex) -Type DWord
        }
        if ($data.OriginalAutoTuning) {
            $null = & netsh int tcp set global autotuninglevel=$($data.OriginalAutoTuning.ToLower()) 2>$null
        }
        foreach ($p in @($data.OriginalAdapterProps)) {
            if ($ifName -and $p.DisplayName) {
                Set-NetAdapterAdvancedProperty -Name $ifName -DisplayName $p.DisplayName -DisplayValue $p.DisplayValue -ErrorAction SilentlyContinue
                Write-Ok "已還原網卡屬性 '$($p.DisplayName)' -> $($p.DisplayValue)"
            }
        }
    }
    "Browser" {
        if ($data.Policies) {
            foreach ($prop in $data.Policies.PSObject.Properties) {
                $regPath = $prop.Name
                $vals = $prop.Value
                foreach ($vProp in $vals.PSObject.Properties) {
                    if ($null -eq $vProp.Value) {
                        Remove-RegistryValueSafe -Path $regPath -Name $vProp.Name
                    } else {
                        Set-RegistryValueSafe -Path $regPath -Name $vProp.Name -Value ([int]$vProp.Value) -Type DWord
                    }
                }
                Write-Ok "已還原瀏覽器 Policy: $regPath"
            }
        }
    }
    "InputLatency" {
        $SUB_USB = "2a737441-1930-4402-8d77-b2bebba308a3"
        $SET_USB = "48e6b7a6-50f5-4782-a5d4-53bb8f07e226"
        if ($null -ne $data.OrigUsbAc) { $null = & powercfg /setacvalueindex SCHEME_CURRENT $SUB_USB $SET_USB ([int]$data.OrigUsbAc) 2>$null }
        if ($null -ne $data.OrigUsbDc) { $null = & powercfg /setdcvalueindex SCHEME_CURRENT $SUB_USB $SET_USB ([int]$data.OrigUsbDc) 2>$null }
        $null = & powercfg /setactive SCHEME_CURRENT 2>$null

        $restoreRegMap = @(
            @{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR"; Name = "AppCaptureEnabled"; Val = $data.AppCaptureEnabled; Type = "DWord" },
            @{ Path = "HKCU:\System\GameConfigStore";                            Name = "GameDVR_Enabled";   Val = $data.GameDVR_Enabled;   Type = "DWord" },
            @{ Path = "HKCU:\Control Panel\Mouse";                               Name = "MouseSpeed";        Val = $data.MouseSpeed;        Type = "String" },
            @{ Path = "HKCU:\Control Panel\Mouse";                               Name = "MouseThreshold1";   Val = $data.MouseThreshold1;   Type = "String" },
            @{ Path = "HKCU:\Control Panel\Mouse";                               Name = "MouseThreshold2";   Val = $data.MouseThreshold2;   Type = "String" }
        )
        foreach ($r in $restoreRegMap) {
            if ($null -eq $r.Val) {
                Remove-RegistryValueSafe -Path $r.Path -Name $r.Name
            } else {
                Set-RegistryValueSafe -Path $r.Path -Name $r.Name -Value $r.Val -Type $r.Type
            }
        }
        Write-Ok "已還原 USB 省電、Game DVR 與滑鼠指標設定。"
    }
    "Startup" {
        foreach ($item in @($data.DisabledStartupItems)) {
            if ($item.RegPath -like "HKLM:*" -and -not (Assert-Administrator -ActionName "還原 HKLM 開機啟動項")) { exit 1 }
            Set-RegistryValueSafe -Path $item.RegPath -Name $item.Name -Value $item.Command -Type String
            Write-Ok "已恢復開機啟動項: $($item.Name)"
        }
    }
    "Storage" {
        if ($data.WasHibernationEnabled -eq $true) {
            if (-not (Assert-Administrator -ActionName "還原系統休眠")) { exit 1 }
            $null = & powercfg /hibernate on 2>$null
            Write-Ok "已重新啟用系統休眠 (hiberfil.sys)。"
        } else {
            Write-Info "此快照無須還原休眠設定。"
        }
    }
    default {
        Write-Warn "未知模組類型: $($target.Module)，請檢視 $($target.BackupDir) 內的 .reg 檔手動匯入。"
    }
}

Write-Ok "快照 $($target.BackupId) 還原程序完成！"
