#Requires -Version 5.1
<#
.SYNOPSIS
    模組 2：網路環境安全優化 + 斷網自動回滾保護 (Optimize-Network.ps1)
.DESCRIPTION
    支援個別選擇：
    - -SetDns <IP>（例如 1.1.1.1 / 8.8.8.8 / 9.9.9.9 / DHCP）
    - -TuneTcp（最佳化 Windows TCP 自動調諧、RSS 與多媒體網路節流）
    - -TuneAdapter（關閉網卡節能降速項目如 EEE / Green Ethernet，僅改動驅動支援項目）
    所有變更套用後皆會執行內外網連通性驗證，若偵測到斷網立即自動回滾至備份快照！
#>
[CmdletBinding()]
param(
    [string]$SetDns = "",
    [switch]$TuneTcp,
    [switch]$TuneAdapter,
    [switch]$WhatIfMode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Common.ps1")

Write-Banner "模組 2：網路環境安全優化（含斷網自動回滾）" "支援個別選擇 DNS / TCP / 網卡調校，套用後自動驗證連通性"

if ([string]::IsNullOrWhiteSpace($SetDns) -and -not $TuneTcp -and -not $TuneAdapter) {
    Write-Warn "未指定任何優化項目。請加上 -SetDns <IP>、-TuneTcp 或 -TuneAdapter（可搭配 -WhatIfMode 預覽）。"
    exit 0
}

$adapter = Get-PrimaryNetworkAdapter
if (-not $adapter) {
    Write-Err "找不到作用中的主要網路介面卡，無法執行網路最佳化。"
    exit 1
}
Write-Info "目標網卡: $($adapter.Name) ($($adapter.InterfaceDescription))"

# 收集目前設定作為備份資料
$origDns = @()
try {
    $d = Get-DnsClientServerAddress -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
    if ($d -and $d.ServerAddresses) { $origDns = @($d.ServerAddresses) }
} catch {}

$mmRegPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"
$origThrottle = Get-RegistryValueSafe -Path $mmRegPath -Name "NetworkThrottlingIndex"
$origTcpGlobal = try { Get-NetTCPSetting -SettingName Internet -ErrorAction SilentlyContinue } catch { $null }

$adapterPropsToTune = @(
    @{ Keyword = "Energy-Efficient Ethernet"; Target = "Disabled" },
    @{ Keyword = "EEE";                       Target = "Disabled" },
    @{ Keyword = "Green Ethernet";            Target = "Disabled" },
    @{ Keyword = "Power Saving Mode";         Target = "Disabled" }
)
$origAdapterProps = @()
$matchedAdapterProps = @()
if ($TuneAdapter) {
    try {
        $advProps = @(Get-NetAdapterAdvancedProperty -Name $adapter.Name -ErrorAction SilentlyContinue)
        foreach ($rule in $adapterPropsToTune) {
            $hit = $advProps | Where-Object { $_.DisplayName -like "*$($rule.Keyword)*" } | Select-Object -First 1
            if ($hit -and $hit.ValidDisplayValues -contains $rule.Target -and $hit.DisplayValue -ne $rule.Target) {
                $origAdapterProps += @{ DisplayName = $hit.DisplayName; DisplayValue = $hit.DisplayValue }
                $matchedAdapterProps += @{ DisplayName = $hit.DisplayName; OldValue = $hit.DisplayValue; NewValue = $rule.Target }
            }
        }
    } catch {}
}

if ($WhatIfMode) {
    if ($SetDns) {
        Write-Info "[預覽] DNS 將從 [$(if ($origDns.Count -gt 0) { $origDns -join ', ' } else { 'DHCP' })] 變更為 [$SetDns]"
    }
    if ($TuneTcp) {
        Write-Info "[預覽] 將設定 TCP AutoTuning=normal、RSS=enabled，並將 NetworkThrottlingIndex 設為 0xffffffff"
    }
    if ($TuneAdapter) {
        if ($matchedAdapterProps.Count -eq 0) {
            Write-Info "[預覽] 目前網卡無須關閉額外節能項目。"
        } else {
            foreach ($p in $matchedAdapterProps) {
                Write-Info "[預覽] 網卡屬性 '$($p.DisplayName)': $($p.OldValue) -> $($p.NewValue)"
            }
        }
    }
    Write-Ok "預覽完成，未寫入任何系統設定。"
    exit 0
}

if (-not (Assert-Administrator -ActionName "網路最佳化")) { exit 1 }

# 套用前先確認目前網路狀態
$preCheck = Test-NetworkConnectivity
Write-Step "變更前網路狀態: 連通=$($preCheck.IsConnected) (Gateway=$($preCheck.GatewayOk), Ping=$($preCheck.ExternalPingOk), DNS=$($preCheck.DnsOk))"

$backup = New-OptimizerBackup -Module "Network" -Description "網路優化前自動備份 ($($adapter.Name))" -Data @{
    InterfaceName          = $adapter.Name
    InterfaceIndex         = $adapter.InterfaceIndex
    OriginalDns            = $origDns
    OriginalThrottleIndex  = $origThrottle
    OriginalAutoTuning     = if ($origTcpGlobal) { [string]$origTcpGlobal.AutoTuningLevelLocal } else { "Normal" }
    OriginalAdapterProps   = $origAdapterProps
} -RegistryKeys @($mmRegPath)

$restoreScript = Join-Path (Split-Path -Parent $PSScriptRoot) "scripts\Restore-Backup.ps1"

try {
    if ($SetDns) {
        if ($SetDns -ieq "DHCP") {
            Write-Step "將 DNS 重設為 DHCP 自動取得..."
            Set-DnsClientServerAddress -InterfaceIndex $adapter.InterfaceIndex -ResetServerAddresses
        } else {
            $fallback = if ($SetDns -eq "1.1.1.1") { "1.0.0.1" } elseif ($SetDns -eq "8.8.8.8") { "8.8.4.4" } elseif ($SetDns -eq "9.9.9.9") { "149.112.112.112" } else { "1.1.1.1" }
            Write-Step "套用 DNS: $SetDns (備援 $fallback)..."
            Set-DnsClientServerAddress -InterfaceIndex $adapter.InterfaceIndex -ServerAddresses @($SetDns, $fallback)
        }
        $null = & ipconfig /flushdns 2>$null
        Write-Ok "已套用 DNS 設定。"
    }

    if ($TuneTcp) {
        Write-Step "套用安全 TCP/IP 調校 (AutoTuning=normal, RSS=enabled, 關閉多媒體節流)..."
        $null = & netsh int tcp set global autotuninglevel=normal 2>$null
        $null = & netsh int tcp set global rss=enabled 2>$null
        Set-RegistryValueSafe -Path $mmRegPath -Name "NetworkThrottlingIndex" -Value ([uint32]4294967295) -Type DWord
        Write-Ok "已套用 TCP/IP 調校。"
    }

    if ($TuneAdapter -and $matchedAdapterProps.Count -gt 0) {
        foreach ($p in $matchedAdapterProps) {
            Write-Step "調整網卡屬性 '$($p.DisplayName)' -> $($p.NewValue)..."
            Set-NetAdapterAdvancedProperty -Name $adapter.Name -DisplayName $p.DisplayName -DisplayValue $p.NewValue -ErrorAction SilentlyContinue
        }
        Write-Step "等待網卡重新連結 (3 秒)..."
        Start-Sleep -Seconds 3
        Write-Ok "已套用網卡驅動屬性調校。"
    }

    # 斷網自動回滾看門狗
    if ($preCheck.IsConnected) {
        Write-Step "執行斷網自動回滾看門狗驗證..."
        Start-Sleep -Seconds 1
        $postCheck = Test-NetworkConnectivity
        if (-not $postCheck.IsConnected) {
            Start-Sleep -Seconds 2
            $postCheck = Test-NetworkConnectivity
        }
        if (-not $postCheck.IsConnected) {
            Write-Err "偵測到套用後網路異常斷線！立即觸發自動回滾保護..."
            & $restoreScript -BackupId $backup.BackupId
            exit 2
        }
        Write-Ok "連通性驗證通過（外網 Ping 與 DNS 解析正常），變更已保留。"
    } else {
        Write-Warn "變更前原為離線狀態，略過自動回滾觸發；如需還原請執行 Restore-Backup.ps1 -BackupId $($backup.BackupId)。"
    }
} catch {
    Write-Err "套用過程發生例外：$($_.Exception.Message)。立即自動回滾..."
    & $restoreScript -BackupId $backup.BackupId
    exit 1
}
