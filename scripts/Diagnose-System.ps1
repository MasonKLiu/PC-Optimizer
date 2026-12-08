#Requires -Version 5.1
<#
.SYNOPSIS
    Windows 6 維度純唯讀全面診斷腳本 (Diagnose-System.ps1)
.DESCRIPTION
    以 100% 純唯讀方式檢測：
    1. 硬體與系統狀態（桌機/筆電/AMD X3D、CPU/RAM/GPU、顯示器更新率、SSD/SMART、高佔用進程）
    2. 網路環境（Wi-Fi 訊號與速率、Ping/Jitter、負載延遲 Bufferbloat、DNS 基準、活躍連線進程）
    3. 瀏覽器（Chrome/Edge 記憶體與 GPU 進程、快取膨脹、記憶體節省器與背景常駐、擴充盤點）
    4. 輸入與卡頓（USB 選擇性暫停、疊加層/鉤子常駐軟體、GPU TDR 錯誤日誌）
    5. 開機與背景（啟動項與非系統排程任務，依 保留/需確認/建議停用 分類）
    6. 儲存與記憶體（安全可清暫存、分頁檔、休眠檔）
    最後輸出 HTML 儀表板、Markdown 與 JSON 報告。
#>
[CmdletBinding()]
param(
    [switch]$Quick,
    [switch]$OpenReport,
    [string]$OutputDir = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

$libDir = Join-Path (Split-Path -Parent $PSScriptRoot) "lib"
. (Join-Path $libDir "Common.ps1")
. (Join-Path $libDir "ReportBuilder.ps1")

$script:Recommendations = New-Object System.Collections.Generic.List[object]
$script:ScoreDeductions = 0

function Add-Recommendation {
    param(
        [ValidateSet("無風險", "需確認", "建議手動")]
        [string]$RiskTier,
        [string]$Dimension,
        [string]$Title,
        [string]$Detail,
        [string]$Command = "",
        [int]$Penalty = 0
    )
    $script:Recommendations.Add([PSCustomObject]@{
        RiskTier  = $RiskTier
        Dimension = $Dimension
        Title     = $Title
        Detail    = $Detail
        Command   = $Command
    })
    $script:ScoreDeductions += $Penalty
}

function Get-FolderSizeSafe {
    param([string]$Path, [int]$MaxFiles = 4000)
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    try {
        $sum = [int64]0
        $count = 0
        foreach ($f in (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue)) {
            $sum += $f.Length
            $count++
            if ($count -ge $MaxFiles) { break }
        }
        return $sum
    } catch {
        return 0
    }
}

# ============================================================================
# 維度 1：硬體與系統狀態
# ============================================================================
function Measure-HardwareDimension {
    param($HwProfile)
    Write-Section "1/6 診斷硬體與系統狀態"

    $cpuLoad = 0
    try {
        $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cpu -and $null -ne $cpu.LoadPercentage) { $cpuLoad = [int]$cpu.LoadPercentage }
    } catch {}

    $ramTotalGB = 0.0; $ramUsedGB = 0.0; $ramUsedPct = 0
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($os) {
            $totalKB = [double]$os.TotalVisibleMemorySize
            $freeKB = [double]$os.FreePhysicalMemory
            $ramTotalGB = [math]::Round($totalKB / 1MB, 1)
            $ramUsedGB = [math]::Round(($totalKB - $freeKB) / 1MB, 1)
            if ($totalKB -gt 0) { $ramUsedPct = [math]::Round((($totalKB - $freeKB) / $totalKB) * 100, 0) }
        }
    } catch {}

    $activePlan = "未知"
    $activePlanGuid = ""
    try {
        $planLine = (& powercfg /getactivescheme 2>$null) -join " "
        if ($planLine -match '([0-9a-fA-F-]{36})\s*\((.+?)\)') {
            $activePlanGuid = $matches[1]
            $activePlan = $matches[2]
        }
    } catch {}

    $gpus = @()
    $displayList = @()
    try {
        $vcs = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue)
        foreach ($vc in $vcs) {
            $hz = if ($vc.CurrentRefreshRate) { "$($vc.CurrentRefreshRate)Hz" } else { "N/A" }
            $res = if ($vc.CurrentHorizontalResolution) { "$($vc.CurrentHorizontalResolution)x$($vc.CurrentVerticalResolution)" } else { "" }
            $gpus += "$($vc.Name) (驅動 $($vc.DriverVersion))"
            if ($res) { $displayList += "$res @ $hz" }
        }
    } catch {}

    $diskSummaries = @()
    $lowSpaceDrives = @()
    try {
        $vols = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction Stop)
        foreach ($v in $vols) {
            if ($v.Size -gt 0) {
                $freePct = [math]::Round(($v.FreeSpace / $v.Size) * 100, 1)
                $freeGB = [math]::Round($v.FreeSpace / 1GB, 1)
                $totalGB = [math]::Round($v.Size / 1GB, 1)
                $diskSummaries += "$($v.DeviceID) 剩餘 ${freeGB}/${totalGB}GB (${freePct}%)"
                if ($freePct -lt 15) { $lowSpaceDrives += "$($v.DeviceID)(${freePct}%)" }
            }
        }
    } catch {
        foreach ($d in ([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady })) {
            if ($d.TotalSize -gt 0) {
                $freePct = [math]::Round(($d.AvailableFreeSpace / $d.TotalSize) * 100, 1)
                $freeGB = [math]::Round($d.AvailableFreeSpace / 1GB, 1)
                $totalGB = [math]::Round($d.TotalSize / 1GB, 1)
                $devId = $d.Name.TrimEnd('\')
                $diskSummaries += "$devId 剩餘 ${freeGB}/${totalGB}GB (${freePct}%)"
                if ($freePct -lt 15) { $lowSpaceDrives += "$devId(${freePct}%)" }
            }
        }
    }

    $smartWarnings = @()
    try {
        $pdisks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
        foreach ($pd in $pdisks) {
            if ($pd.HealthStatus -and $pd.HealthStatus -ne "Healthy") {
                $smartWarnings += "$($pd.FriendlyName): $($pd.HealthStatus)"
            }
            try {
                $rel = Get-StorageReliabilityCounter -PhysicalDisk $pd -ErrorAction SilentlyContinue
                if ($rel) {
                    if ($rel.Wear -and $rel.Wear -ge 85) { $smartWarnings += "$($pd.FriendlyName) 磨損度 $($rel.Wear)%" }
                    if ($rel.Temperature -and $rel.Temperature -ge 65) { $smartWarnings += "$($pd.FriendlyName) 溫度 $($rel.Temperature)°C" }
                }
            } catch {}
        }
    } catch {}

    $topProcs = @(Get-Process -ErrorAction SilentlyContinue | Sort-Object WorkingSet64 -Descending | Select-Object -First 5 | ForEach-Object {
        [PSCustomObject]@{
            Name     = $_.ProcessName
            MemoryMB = [math]::Round($_.WorkingSet64 / 1MB, 1)
        }
    })

    if ($ramUsedPct -ge 85) {
        Add-Recommendation -RiskTier "需確認" -Dimension "硬體與系統" -Title "記憶體佔用偏高 (${ramUsedPct}%)" `
            -Detail "目前記憶體已使用 ${ramUsedGB}/${ramTotalGB} GB，建議檢查瀏覽器與背景啟動項。" `
            -Command ".\scripts\Optimize-Browser.ps1 -EnableMemorySaver" -Penalty 8
    }
    if ($lowSpaceDrives.Count -gt 0) {
        Add-Recommendation -RiskTier "無風險" -Dimension "硬體與系統" -Title "磁碟剩餘空間不足 ($($lowSpaceDrives -join ', '))" `
            -Detail "SSD 剩餘空間低於 15% 會明顯影響寫入壽命與快取效能，建議先清理安全暫存檔。" `
            -Command ".\scripts\Optimize-Storage.ps1 -CleanTemp" -Penalty 10
    }
    if ($smartWarnings.Count -gt 0) {
        Add-Recommendation -RiskTier "建議手動" -Dimension "硬體與系統" -Title "偵測到磁碟健康/溫度異常" `
            -Detail "異常項目：$($smartWarnings -join '；')。請立即備份重要資料並檢查散熱或更換硬碟。" -Penalty 15
    }
    if ($HwProfile.DeviceType -eq "Desktop" -and -not $HwProfile.IsAmdX3D -and $activePlan -match '省電|Power saver') {
        Add-Recommendation -RiskTier "無風險" -Dimension "硬體與系統" -Title "桌上型電腦目前使用省電計畫" `
            -Detail "可切換為高效能或平衡計畫以釋放完整 CPU 效能。" `
            -Command ".\scripts\Optimize-SystemPower.ps1 -AutoAdapt" -Penalty 6
    } elseif ($HwProfile.IsAmdX3D -and $activePlan -notmatch '平衡|Balanced') {
        Add-Recommendation -RiskTier "需確認" -Dimension "硬體與系統" -Title "AMD X3D 建議維持平衡電源計畫" `
            -Detail "目前為 $activePlan。AMD 官方建議 X3D 使用「平衡」以確保 3D V-Cache 核心停車調度正常。" `
            -Command ".\scripts\Optimize-SystemPower.ps1 -AutoAdapt" -Penalty 5
    }

    $diskText = ($diskSummaries -join " | ")
    if ($smartWarnings.Count -gt 0) { $diskText += " [警告: $($smartWarnings -join ', ')]" }
    elseif ($diskText) { $diskText += " (SMART 正常)" }

    Write-Ok "CPU: ${cpuLoad}% | RAM: ${ramUsedGB}/${ramTotalGB}GB (${ramUsedPct}%) | 電源: $activePlan"
    return [PSCustomObject]@{
        CpuLoadPercent  = $cpuLoad
        RamTotalGB      = $ramTotalGB
        RamUsedGB       = $ramUsedGB
        RamUsedPercent  = $ramUsedPct
        ActivePowerPlan = $activePlan
        ActivePlanGuid  = $activePlanGuid
        GpuSummary      = if ($gpus.Count -gt 0) { $gpus -join " ; " } else { "未偵測" }
        DisplaysSummary = if ($displayList.Count -gt 0) { $displayList -join " ; " } else { "未偵測" }
        DisksSummary    = if ($diskText) { $diskText } else { "未偵測" }
        SmartWarnings   = $smartWarnings
        TopProcesses    = $topProcs
    }
}

# ============================================================================
# 維度 2：網路環境（含 Bufferbloat 負載延遲波動與 DNS 基準）
# ============================================================================
function Measure-NetworkDimension {
    param([switch]$QuickMode)
    Write-Section "2/6 診斷網路環境"

    $adapter = Get-PrimaryNetworkAdapter
    $adapterName = if ($adapter) { "$($adapter.Name) ($($adapter.InterfaceDescription))" } else { "未偵測" }
    $linkSpeed = if ($adapter -and $adapter.LinkSpeed) { [string]$adapter.LinkSpeed } else { "N/A" }

    $wifiSignal = "非 Wi-Fi / 有線連線"
    try {
        $wlan = (& netsh wlan show interfaces 2>$null) -join "`n"
        if ($wlan -match 'State\s*:\s*connected|狀態\s*:\s*已連線') {
            $sig = if ($wlan -match '(?:Signal|訊號)\s*:\s*(\d+%)') { $matches[1] } else { "未知" }
            $rx = if ($wlan -match '(?:Receive rate|接收速率).*?:\s*([\d.]+)') { "$($matches[1]) Mbps" } else { "" }
            $wifiSignal = "訊號 $sig" + $(if ($rx) { " / 速率 $rx" } else { "" })
        }
    } catch {}

    # 空載 Ping 與 Jitter
    $idlePings = New-Object System.Collections.Generic.List[double]
    $pingObj = New-Object System.Net.NetworkInformation.Ping
    for ($i = 0; $i -lt 6; $i++) {
        try {
            $r = $pingObj.Send("1.1.1.1", 1500)
            if ($r.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                $idlePings.Add([double]$r.RoundtripTime)
            }
        } catch {}
        Start-Sleep -Milliseconds 120
    }
    $idlePingMs = if ($idlePings.Count -gt 0) { [math]::Round(($idlePings | Measure-Object -Average).Average, 1) } else { -1 }
    $idleJitterMs = 0.0
    if ($idlePings.Count -ge 2) {
        $diffs = @()
        for ($i = 1; $i -lt $idlePings.Count; $i++) { $diffs += [math]::Abs($idlePings[$i] - $idlePings[$i - 1]) }
        $idleJitterMs = [math]::Round(($diffs | Measure-Object -Average).Average, 1)
    }

    # 負載延遲波動 (Bufferbloat)
    $bufferbloatDelta = $null
    $bufferbloatSummary = "快速模式已略過"
    if (-not $QuickMode -and $idlePingMs -ge 0) {
        try {
            $wc = New-Object System.Net.WebClient
            $uri = New-Object System.Uri("https://speed.cloudflare.com/__down?bytes=12000000")
            $task = $wc.DownloadDataTaskAsync($uri)
            $loadedPings = New-Object System.Collections.Generic.List[double]
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while (-not $task.IsCompleted -and $sw.ElapsedMilliseconds -lt 4000) {
                try {
                    $r = $pingObj.Send("1.1.1.1", 1500)
                    if ($r.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                        $loadedPings.Add([double]$r.RoundtripTime)
                    }
                } catch {}
                Start-Sleep -Milliseconds 250
            }
            if (-not $task.IsCompleted) { $wc.CancelAsync() }
            $wc.Dispose()
            if ($loadedPings.Count -gt 0) {
                $loadedAvg = [math]::Round(($loadedPings | Measure-Object -Average).Average, 1)
                $bufferbloatDelta = [math]::Round($loadedAvg - $idlePingMs, 1)
                $grade = if ($bufferbloatDelta -le 15) { "優秀" } elseif ($bufferbloatDelta -le 45) { "普通" } else { "偏高 (有緩衝膨脹)" }
                $bufferbloatSummary = "負載 ${loadedAvg}ms (增加 +${bufferbloatDelta}ms, $grade)"
                if ($bufferbloatDelta -gt 45) {
                    Add-Recommendation -RiskTier "需確認" -Dimension "網路環境" -Title "滿載延遲波動偏高 (+${bufferbloatDelta}ms)" `
                        -Detail "下載負載時延遲顯著上升，建議套用低延遲 TCP/網卡調校，或在路由器開啟 SQM/QoS。" `
                        -Command ".\scripts\Optimize-Network.ps1 -TuneTcp -TuneAdapter" -Penalty 8
                }
            } else {
                $bufferbloatSummary = "離線或無法連線測速端點"
            }
        } catch {
            $bufferbloatSummary = "無法執行負載測速（離線或受限環境）"
        }
    }
    $pingObj.Dispose()

    # 目前 DNS 與常見公共 DNS 基準測試
    $currentDnsList = @()
    if ($adapter) {
        try {
            $dnsInfo = Get-DnsClientServerAddress -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($dnsInfo -and $dnsInfo.ServerAddresses) { $currentDnsList = @($dnsInfo.ServerAddresses) }
        } catch {}
    }
    $currentDns = if ($currentDnsList.Count -gt 0) { $currentDnsList -join ", " } else { "DHCP 自動" }

    $dnsCandidates = @(
        @{ Name = "Cloudflare"; IP = "1.1.1.1" },
        @{ Name = "Google";     IP = "8.8.8.8" },
        @{ Name = "Quad9";      IP = "9.9.9.9" },
        @{ Name = "HiNet";      IP = "168.95.1.1" }
    )
    $dnsResults = @()
    foreach ($c in $dnsCandidates) {
        try {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $null = Resolve-DnsName -Name "www.cloudflare.com" -Server $c.IP -Type A -DnsOnly -QuickTimeout -ErrorAction Stop
            $sw.Stop()
            $dnsResults += [PSCustomObject]@{ Name = $c.Name; IP = $c.IP; Ms = $sw.ElapsedMilliseconds }
        } catch {}
    }
    $fastestDnsObj = $dnsResults | Sort-Object Ms | Select-Object -First 1
    $fastestDns = if ($fastestDnsObj) { "$($fastestDnsObj.Name) ($($fastestDnsObj.IP), $($fastestDnsObj.Ms)ms)" } else { "無法測試" }

    if ($fastestDnsObj -and ($currentDnsList -notcontains $fastestDnsObj.IP)) {
        Add-Recommendation -RiskTier "無風險" -Dimension "網路環境" -Title "可切換至本機實測最快 DNS ($($fastestDnsObj.Name))" `
            -Detail "實測 $($fastestDnsObj.IP) 回應僅 $($fastestDnsObj.Ms)ms，且支援斷網自動回滾保護。" `
            -Command ".\scripts\Optimize-Network.ps1 -SetDns $($fastestDnsObj.IP)" -Penalty 4
    }

    # 背景活躍連線進程
    $topNetApps = @()
    try {
        $conns = @(Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue)
        $grouped = $conns | Group-Object OwningProcess | Sort-Object Count -Descending | Select-Object -First 5
        foreach ($g in $grouped) {
            $pName = try { (Get-Process -Id ([int]$g.Name) -ErrorAction Stop).ProcessName } catch { "PID:$($g.Name)" }
            $topNetApps += "$pName ($($g.Count) 連線)"
        }
    } catch {}

    Write-Ok "網卡: $adapterName | Ping: ${idlePingMs}ms (Jitter ${idleJitterMs}ms) | DNS: $fastestDns"
    return [PSCustomObject]@{
        AdapterName              = $adapterName
        LinkSpeed                = $linkSpeed
        WifiSignal               = $wifiSignal
        IdlePingMs               = $idlePingMs
        IdleJitterMs             = $idleJitterMs
        BufferbloatDeltaMs       = $bufferbloatDelta
        BufferbloatSummary       = $bufferbloatSummary
        CurrentDns               = $currentDns
        FastestDns               = $fastestDns
        FastestDnsIp             = if ($fastestDnsObj) { $fastestDnsObj.IP } else { "" }
        ActiveNetworkAppsSummary = if ($topNetApps.Count -gt 0) { $topNetApps -join "、" } else { "無顯著背景連線" }
    }
}

# ============================================================================
# 維度 3：瀏覽器（Chrome / Edge）
# ============================================================================
function Measure-BrowserDimension {
    Write-Section "3/6 診斷瀏覽器（Chrome / Edge）"

    $browserDefs = @(
        @{ Name = "Chrome"; Proc = "chrome"; UserData = Join-Path $env:LOCALAPPDATA "Google\Chrome\User Data" },
        @{ Name = "Edge";   Proc = "msedge"; UserData = Join-Path $env:LOCALAPPDATA "Microsoft\Edge\User Data" }
    )

    $totalMemBytes = [int64]0
    $totalProcCount = 0
    $totalCacheBytes = [int64]0
    $totalExtCount = 0
    $adblockCount = 0
    $heavyExtNames = New-Object System.Collections.Generic.List[string]
    $bgModeEnabledBrowsers = @()
    $memSaverOffBrowsers = @()

    foreach ($b in $browserDefs) {
        $procs = @(Get-Process -Name $b.Proc -ErrorAction SilentlyContinue)
        $totalProcCount += $procs.Count
        foreach ($p in $procs) { $totalMemBytes += $p.WorkingSet64 }

        if (-not (Test-Path -LiteralPath $b.UserData)) { continue }

        # 安全快取掃描（絕不碰 Cookies / Login Data）
        $profiles = @(Get-ChildItem -LiteralPath $b.UserData -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -eq "Default" -or $_.Name -match '^Profile \d+$' })
        foreach ($prof in $profiles) {
            foreach ($sub in @("Cache", "Code Cache", "GPUCache")) {
                $cPath = Join-Path $prof.FullName $sub
                if (Test-Path -LiteralPath $cPath) {
                    $totalCacheBytes += Get-FolderSizeSafe -Path $cPath -MaxFiles 2500
                }
            }

            # 讀取 Preferences（純唯讀）
            $prefFile = Join-Path $prof.FullName "Preferences"
            if (Test-Path -LiteralPath $prefFile -ErrorAction SilentlyContinue) {
                try {
                    $pref = Get-Content -LiteralPath $prefFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($pref.PSObject.Properties['background_mode'] -and $pref.background_mode.enabled -eq $true) {
                        $bgModeEnabledBrowsers += $b.Name
                    }
                    $memSaverOn = $false
                    if ($pref.PSObject.Properties['performance_tuning'] -and $pref.performance_tuning.PSObject.Properties['high_efficiency_mode']) {
                        $memSaverOn = ([int]$pref.performance_tuning.high_efficiency_mode.state -gt 0)
                    }
                    if (-not $memSaverOn) { $memSaverOffBrowsers += $b.Name }
                } catch {}
            }

            # 掃描擴充套件
            $extDir = Join-Path $prof.FullName "Extensions"
            if (Test-Path -LiteralPath $extDir) {
                $extIds = @(Get-ChildItem -LiteralPath $extDir -Directory -ErrorAction SilentlyContinue)
                $totalExtCount += $extIds.Count
                foreach ($eid in $extIds) {
                    $verDir = Get-ChildItem -LiteralPath $eid.FullName -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($verDir) {
                        $mf = Join-Path $verDir.FullName "manifest.json"
                        if (Test-Path -LiteralPath $mf -ErrorAction SilentlyContinue) {
                            try {
                                $mObj = Get-Content -LiteralPath $mf -Raw -Encoding UTF8 | ConvertFrom-Json
                                $eName = [string]$mObj.name
                                if ($eName -match 'AdBlock|uBlock|AdGuard|ABP') { $adblockCount++ }
                                if ($eName -match 'Grammarly|Honey|LastPass|McAfee|Avast|Kaspersky') {
                                    $heavyExtNames.Add("$($b.Name): $eName")
                                }
                            } catch {}
                        }
                    }
                }
            }
        }
    }

    if ($totalCacheBytes -ge 300MB) {
        Add-Recommendation -RiskTier "無風險" -Dimension "瀏覽器" -Title "瀏覽器快取偏大 ($(Format-Bytes $totalCacheBytes))" `
            -Detail "僅清理 Cache/Code Cache/GPUCache，嚴格保留 Cookie、登入狀態與書籤。" `
            -Command ".\scripts\Optimize-Browser.ps1 -CleanCache" -Penalty 6
    }
    if (@($memSaverOffBrowsers | Select-Object -Unique).Count -gt 0 -or @($bgModeEnabledBrowsers | Select-Object -Unique).Count -gt 0) {
        Add-Recommendation -RiskTier "無風險" -Dimension "瀏覽器" -Title "可啟用瀏覽器記憶體節省器與停用背景常駐" `
            -Detail "透過瀏覽器官方 Policy 降低閒置分頁記憶體並避免關閉視窗後繼續佔用資源。" `
            -Command ".\scripts\Optimize-Browser.ps1 -EnableMemorySaver -DisableBackgroundMode" -Penalty 5
    }
    if ($adblockCount -ge 2) {
        Add-Recommendation -RiskTier "建議手動" -Dimension "瀏覽器" -Title "偵測到安裝多個廣告攔截擴充 ($adblockCount 個)" `
            -Detail "同時啟用多個廣告攔截器會加倍消耗 CPU 與 RAM，建議手動只保留一個（如 uBlock Origin）。" -Penalty 5
    }

    $dupText = if ($adblockCount -ge 2) { "偵測到 $adblockCount 個重複廣告攔截器" }
               elseif ($heavyExtNames.Count -gt 0) { ($heavyExtNames | Select-Object -Unique) -join "、" }
               else { "未發現明顯重複或異常高耗能擴充" }

    Write-Ok "瀏覽器記憶體: $(Format-Bytes $totalMemBytes) ($totalProcCount 進程) | 可清快取: $(Format-Bytes $totalCacheBytes) | 擴充: $totalExtCount 個"
    return [PSCustomObject]@{
        TotalProcessCount       = $totalProcCount
        TotalProcessMemoryBytes = $totalMemBytes
        TotalProcessMemoryText  = Format-Bytes $totalMemBytes
        TotalCleanableCacheBytes = $totalCacheBytes
        TotalCleanableCacheText = Format-Bytes $totalCacheBytes
        TotalExtensionCount     = $totalExtCount
        DuplicateOrHeavySummary = $dupText
    }
}

# ============================================================================
# 維度 4：輸入與卡頓（USB 省電、疊加層/鉤子、GPU TDR 日誌）
# ============================================================================
function Measure-InputLatencyDimension {
    param($HwProfile)
    Write-Section "4/6 診斷輸入與卡頓"

    $usbSuspendState = "未知"
    try {
        $q = (& powercfg /query SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 2>$null) -join "`n"
        if ($q -match 'Current AC Power Setting Index:\s*0x00000001|目前的 AC 電源設定索引:\s*0x00000001') {
            $usbSuspendState = "已啟用 (插電時)"
        } elseif ($q -match 'Current AC Power Setting Index:\s*0x00000000|目前的 AC 電源設定索引:\s*0x00000000') {
            $usbSuspendState = "已停用 (最佳)"
        }
    } catch {}

    $knownOverlays = @(
        @{ Proc = "GameBar";         Label = "Xbox Game Bar" },
        @{ Proc = "NVIDIA Overlay";  Label = "NVIDIA Overlay" },
        @{ Proc = "nvsphelper64";    Label = "GeForce Experience Overlay" },
        @{ Proc = "RTSS";            Label = "RivaTuner (RTSS)" },
        @{ Proc = "Overwolf";        Label = "Overwolf 疊加層" },
        @{ Proc = "NahimicService";  Label = "Nahimic 音訊鉤子" },
        @{ Proc = "ArmouryCrate";    Label = "ASUS Armoury Crate" },
        @{ Proc = "iCUE";            Label = "Corsair iCUE" },
        @{ Proc = "RazerSynapse";    Label = "Razer Synapse" },
        @{ Proc = "lghub";           Label = "Logitech G HUB" },
        @{ Proc = "Discord";         Label = "Discord (注意是否開啟遊戲內疊加層)" }
    )
    $runningNames = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
    $foundOverlays = @()
    foreach ($ov in $knownOverlays) {
        if ($runningNames -contains $ov.Proc) { $foundOverlays += $ov.Label }
    }

    $gpuErrorCount = 0
    try {
        $since = (Get-Date).AddDays(-7)
        $evts = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $since; Level = @(1, 2, 3) } -MaxEvents 200 -ErrorAction SilentlyContinue |
            Where-Object { $_.ProviderName -match 'Display|nvlddmkm|amdkmdag|igfx' -or $_.Id -eq 4101 })
        $gpuErrorCount = $evts.Count
    } catch {}

    if ($usbSuspendState -match '已啟用') {
        $tier = if ($HwProfile.DeviceType -eq "Desktop") { "無風險" } else { "需確認" }
        Add-Recommendation -RiskTier $tier -Dimension "輸入與卡頓" -Title "USB 選擇性暫停處於啟用狀態" `
            -Detail "可能導致滑鼠/鍵盤微頓或喚醒延遲。桌機建議停用，筆電可依續航需求決定。" `
            -Command ".\scripts\Optimize-InputLatency.ps1 -DisableUsbSuspend" -Penalty 5
    }
    if ($foundOverlays.Count -ge 2) {
        Add-Recommendation -RiskTier "需確認" -Dimension "輸入與卡頓" -Title "偵測到多個畫面疊加層/外設鉤子常駐 ($($foundOverlays.Count) 個)" `
            -Detail "偵測到：$($foundOverlays -join '、')。多層疊加層易造成遊戲掉幀與滑鼠輸入延遲。" `
            -Command ".\scripts\Optimize-InputLatency.ps1 -DisableGameDvr" -Penalty 6
    }
    if ($gpuErrorCount -gt 0) {
        Add-Recommendation -RiskTier "建議手動" -Dimension "輸入與卡頓" -Title "近 7 日發現 $gpuErrorCount 筆 GPU 驅動重置 (TDR) 日誌" `
            -Detail "建議手動更新顯示卡驅動程式，或以 DDU 乾淨重裝並確認顯卡供電與溫度。" -Penalty 10
    }

    Write-Ok "USB 省電: $usbSuspendState | 疊加層/鉤子: $($foundOverlays.Count) 個 | GPU 錯誤: $gpuErrorCount 筆"
    return [PSCustomObject]@{
        UsbSelectiveSuspendState = $usbSuspendState
        DetectedOverlays         = $foundOverlays
        OverlayHookSummary       = if ($foundOverlays.Count -gt 0) { $foundOverlays -join "、" } else { "無常見衝突疊加層常駐" }
        GpuErrorCount            = $gpuErrorCount
    }
}

# ============================================================================
# 維度 5：開機與背景（保留 / 需確認 / 建議停用）
# ============================================================================
function Measure-StartupDimension {
    Write-Section "5/6 診斷開機與背景項目"

    $items = New-Object System.Collections.Generic.List[object]
    $regLocations = @(
        @{ Scope = "HKCU"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" },
        @{ Scope = "HKLM"; Path = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run" },
        @{ Scope = "HKLM32"; Path = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run" }
    )

    $suggestDisableRegex = 'Adobe|Creative Cloud|Spotify|Steam|EpicGames|Discord|Teams|Skype|OneDrive|CCleaner|iTunes|QuickTime|Cortana|WebHelper|Updater|UpdateCheck|EdgeUpdate'
    $keepRegex = 'SecurityHealth|Windows Defender|Realtek|RtkAud|Intel|AMD|NVIDIA|Synaptics|Touchpad|Bluetooth|IME|InputMethod'

    foreach ($loc in $regLocations) {
        if (-not (Test-Path -LiteralPath $loc.Path)) { continue }
        $props = Get-ItemProperty -LiteralPath $loc.Path -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        foreach ($p in $props.PSObject.Properties) {
            if ($p.Name -match '^PS(Path|ParentPath|ChildName|Drive|Provider)$') { continue }
            $cmd = [string]$p.Value
            $category = "需確認"
            if ((Test-IsProtectedSystemItem -Name $p.Name -CommandOrPath $cmd) -or ("$($p.Name) $cmd" -match $keepRegex)) {
                $category = "保留"
            } elseif ("$($p.Name) $cmd" -match $suggestDisableRegex) {
                $category = "建議停用"
            }
            $items.Add([PSCustomObject]@{
                Name     = $p.Name
                Source   = $loc.Scope
                RegPath  = $loc.Path
                Command  = $cmd
                Category = $category
            })
        }
    }

    $thirdPartyTasks = 0
    try {
        $tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
            $_.State -in @("Ready", "Running") -and $_.TaskPath -notlike "\Microsoft\*"
        })
        $thirdPartyTasks = $tasks.Count
    } catch {}

    $keepCount = @($items | Where-Object { $_.Category -eq "保留" }).Count
    $confirmCount = @($items | Where-Object { $_.Category -eq "需確認" }).Count
    $disableCount = @($items | Where-Object { $_.Category -eq "建議停用" }).Count

    if ($disableCount -gt 0) {
        Add-Recommendation -RiskTier "需確認" -Dimension "開機與背景" -Title "發現 $disableCount 項建議停用的開機啟動項" `
            -Detail "可透過互動式啟動管理模組逐項勾選停用（非刪除，隨時可一鍵還原）。" `
            -Command ".\scripts\Optimize-Startup.ps1 -Interactive" -Penalty ([math]::Min(10, $disableCount * 2))
    }

    Write-Ok "啟動項總計: $($items.Count) (保留:$keepCount / 需確認:$confirmCount / 建議停用:$disableCount) | 第三方排程: $thirdPartyTasks"
    return [PSCustomObject]@{
        StartupTotal        = $items.Count
        KeepCount           = $keepCount
        ConfirmCount        = $confirmCount
        DisableCount        = $disableCount
        ThirdPartyTaskCount = $thirdPartyTasks
        Items               = $items.ToArray()
    }
}

# ============================================================================
# 維度 6：儲存與記憶體（暫存檔、快取、虛擬記憶體、休眠檔）
# ============================================================================
function Measure-StorageDimension {
    param($HwProfile)
    Write-Section "6/6 診斷儲存與記憶體"

    $cleanTargets = @(
        @{ Label = "使用者暫存 (User Temp)";       Path = $env:TEMP },
        @{ Label = "系統暫存 (Windows Temp)";      Path = "C:\Windows\Temp" },
        @{ Label = "Windows Update 下載快取";      Path = "C:\Windows\SoftwareDistribution\Download" },
        @{ Label = "DirectX 著色器快取";           Path = (Join-Path $env:LOCALAPPDATA "D3DSCache") }
    )
    $totalCleanBytes = [int64]0
    $breakdown = @()
    foreach ($t in $cleanTargets) {
        $sz = Get-FolderSizeSafe -Path $t.Path -MaxFiles 3000
        $totalCleanBytes += $sz
        $breakdown += [PSCustomObject]@{ Label = $t.Label; Path = $t.Path; SizeBytes = $sz; SizeText = Format-Bytes $sz }
    }

    $pagefileSummary = "系統自動管理"
    try {
        $pf = @(Get-CimInstance -ClassName Win32_PageFileUsage -ErrorAction SilentlyContinue)
        if ($pf.Count -gt 0) {
            $pfParts = foreach ($p in $pf) { "$($p.Name): 已配置 $($p.AllocatedBaseSize)MB (峰值 $($p.PeakUsage)MB)" }
            $pagefileSummary = $pfParts -join " | "
        }
    } catch {}

    $hiberSize = 0
    $hiberSummary = "未啟用"
    if (Test-Path -LiteralPath "C:\hiberfil.sys") {
        try {
            $fi = Get-Item -LiteralPath "C:\hiberfil.sys" -Force -ErrorAction Stop
            $hiberSize = $fi.Length
            $hiberSummary = "已啟用 ($(Format-Bytes $hiberSize))"
        } catch {
            $hiberSummary = "已啟用"
        }
    }

    if ($totalCleanBytes -ge 500MB) {
        Add-Recommendation -RiskTier "無風險" -Dimension "儲存與記憶體" -Title "可安全清理 $(Format-Bytes $totalCleanBytes) 系統暫存檔" `
            -Detail "僅清理 Temp 與安全快取目錄，絕不觸碰個人文件與登入資料。" `
            -Command ".\scripts\Optimize-Storage.ps1 -CleanTemp" -Penalty 6
    }
    if ($HwProfile.DeviceType -eq "Desktop" -and $hiberSize -ge 4GB) {
        Add-Recommendation -RiskTier "需確認" -Dimension "儲存與記憶體" -Title "桌機休眠檔佔用 $(Format-Bytes $hiberSize)" `
            -Detail "桌上型電腦若不使用休眠與快速啟動，可安全停用休眠以釋放 C 槽空間。" `
            -Command ".\scripts\Optimize-Storage.ps1 -DisableHibernation" -Penalty 3
    }

    Write-Ok "可安全清理暫存: $(Format-Bytes $totalCleanBytes) | 分頁檔: $pagefileSummary | 休眠檔: $hiberSummary"
    return [PSCustomObject]@{
        TotalCleanableBytes = $totalCleanBytes
        TotalCleanableText  = Format-Bytes $totalCleanBytes
        CleanBreakdown      = $breakdown
        PagefileSummary     = $pagefileSummary
        HiberfileBytes      = $hiberSize
        HiberfileSummary    = $hiberSummary
    }
}

# ============================================================================
# 主流程
# ============================================================================
Write-Banner "PC-Optimizer — Windows 6 維度純唯讀診斷" "安全紅線已鎖定：絕不修改系統、不碰 Defender/Update/個人資料與 Cookie"

$hwProfile = Get-HardwareProfile
Write-Info "機型: $($hwProfile.DeviceType) | CPU: $($hwProfile.CpuName)"
foreach ($n in $hwProfile.AdaptationNotes) { Write-Info $n }

$osInfo = $null
try {
    $osInfo = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
} catch {}

$dimHardware = Measure-HardwareDimension -HwProfile $hwProfile
$dimNetwork  = Measure-NetworkDimension -QuickMode:$Quick
$dimBrowser  = Measure-BrowserDimension
$dimInput    = Measure-InputLatencyDimension -HwProfile $hwProfile
$dimStartup  = Measure-StartupDimension
$dimStorage  = Measure-StorageDimension -HwProfile $hwProfile

$healthScore = [math]::Max(20, [math]::Min(100, 100 - $script:ScoreDeductions))
$healthGrade = if ($healthScore -ge 85) { "優秀" } elseif ($healthScore -ge 70) { "良好" } elseif ($healthScore -ge 55) { "可優化" } else { "建議立即調校" }

$report = [PSCustomObject]@{
    SchemaVersion   = "1.0"
    Timestamp       = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Mode            = if ($Quick) { "ReadOnly-Quick" } else { "ReadOnly-Full" }
    HealthScore     = $healthScore
    HealthGrade     = $healthGrade
    SystemInfo      = [PSCustomObject]@{
        ComputerName = $env:COMPUTERNAME
        UserName     = $env:USERNAME
        OsCaption    = if ($osInfo) { $osInfo.Caption } else { "Windows" }
        OsBuild      = if ($osInfo) { $osInfo.BuildNumber } else { "" }
    }
    HardwareProfile = $hwProfile
    Dimensions      = [PSCustomObject]@{
        Hardware     = $dimHardware
        Network      = $dimNetwork
        Browser      = $dimBrowser
        InputLatency = $dimInput
        Startup      = $dimStartup
        Storage      = $dimStorage
    }
    Recommendations = $script:Recommendations.ToArray()
}

Write-Section "產出檢驗報告"
$files = Export-DiagnosticReports -Report $report -OutputDir $OutputDir
Write-Ok "綜合健康評分: $healthScore / 100 ($healthGrade)"
Write-Ok "HTML 儀表板: $($files.HtmlPath)"
Write-Ok "Markdown 報告: $($files.MdPath)"
Write-Ok "JSON 數據檔: $($files.JsonPath)"

if ($OpenReport -and (Test-Path -LiteralPath $files.HtmlPath)) {
    Start-Process $files.HtmlPath
}
