#Requires -Version 5.1
<#
.SYNOPSIS
    PC-Optimizer 共用函式庫 (Common.ps1)
.DESCRIPTION
    提供權限檢查、主控台輸出、機型與 CPU 架構偵測（桌機/筆電/AMD X3D）、
    安全紅線守衛（禁止觸碰 Defender/Update/個人資料/瀏覽器登入態）、
    自動快照備份與單次還原腳本產生、網路連通看門狗與通用工具函式。
#>

Set-StrictMode -Version Latest

function Get-PCOptimizerRoot {
    return (Split-Path -Parent $PSScriptRoot)
}

function Get-PCOptimizerBackupDir {
    $dir = Join-Path (Get-PCOptimizerRoot) "backups"
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

function Get-PCOptimizerReportDir {
    $dir = Join-Path (Get-PCOptimizerRoot) "reports"
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

function Test-IsAdministrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Assert-Administrator {
    param(
        [string]$ActionName = "此系統最佳化操作"
    )
    if (-not (Test-IsAdministrator)) {
        Write-Err "$ActionName 需要「系統管理員 (Administrator)」權限才能套用。"
        Write-Info "請以系統管理員身分開啟 PowerShell，或雙擊 PCOptimizer.bat 執行。"
        return $false
    }
    return $true
}

function Write-Banner {
    param(
        [string]$Title,
        [string]$Subtitle = ""
    )
    $line = "=" * 72
    Write-Host ""
    Write-Host $line -ForegroundColor Cyan
    Write-Host "  $Title" -ForegroundColor White
    if ($Subtitle) {
        Write-Host "  $Subtitle" -ForegroundColor DarkGray
    }
    Write-Host $line -ForegroundColor Cyan
}

function Write-Section {
    param([string]$Title)
    Write-Host ""
    Write-Host ">>> $Title" -ForegroundColor Cyan
}

function Write-Step {
    param([string]$Message)
    Write-Host "  [*] $Message" -ForegroundColor Gray
}

function Write-Ok {
    param([string]$Message)
    Write-Host "  [+] $Message" -ForegroundColor Green
}

function Write-Warn {
    param([string]$Message)
    Write-Host "  [!] $Message" -ForegroundColor Yellow
}

function Write-Err {
    param([string]$Message)
    Write-Host "  [X] $Message" -ForegroundColor Red
}

function Write-Info {
    param([string]$Message)
    Write-Host "  [i] $Message" -ForegroundColor DarkCyan
}

function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -lt 0) { return "0 B" }
    if ($Bytes -ge 1TB) { return ("{0:N2} TB" -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ("{0:N2} GB" -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N1} MB" -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ("{0:N1} KB" -f ($Bytes / 1KB)) }
    return ("{0:N0} B" -f $Bytes)
}

function Write-Utf8File {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content,
        [switch]$WithBom
    )
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $enc = New-Object System.Text.UTF8Encoding([bool]$WithBom)
    [System.IO.File]::WriteAllText($Path, $Content, $enc)
}

function ConvertTo-HtmlEncoded {
    param([AllowNull()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return "" }
    return [System.Net.WebUtility]::HtmlEncode($Text)
}

# ============================================================================
# 安全紅線守衛 (Safety Red-Line Guard)
# 嚴禁停用 Defender / Windows Update / Firewall，嚴禁刪除個人資料 / Cookie / 登入態
# ============================================================================

$script:ProtectedNamePatterns = @(
    'WinDefend', 'WdNisSvc', 'Sense', 'SecurityHealth', 'MsMpEng', 'Windows Defender', 'Defender',
    'wuauserv', 'UsoSvc', 'WaaSMedic', 'TrustedInstaller', 'WindowsUpdate', 'Windows Update',
    'mpssvc', 'BFE', 'Firewall', 'BitLocker', 'BDESVC', 'SmartScreen', 'Credential',
    'EventLog', 'PlugPlay', 'Power', 'RpcSs', 'SamSs', 'VaultSvc', 'Winmgmt', 'LSM'
)

$script:ProtectedPathFragments = @(
    '\Cookies', '\Network\Cookies', '\Login Data', '\Web Data', '\Bookmarks',
    '\History', '\Local Storage', '\IndexedDB', '\Session Storage', '\Sessions',
    '\Sync Data', '\Extension State', '\Preferences', '\Secure Preferences',
    '\Documents', '\Desktop', '\Pictures', '\Videos', '\Music', '\Downloads', '\OneDrive'
)

function Test-IsProtectedSystemItem {
    param(
        [string]$Name = "",
        [string]$CommandOrPath = ""
    )
    $combined = "$Name $CommandOrPath"
    foreach ($pat in $script:ProtectedNamePatterns) {
        if ($combined -match [regex]::Escape($pat)) {
            return $true
        }
    }
    return $false
}

function Test-IsPathSafeToClean {
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $normalized = $Path.TrimEnd('\')
    if ($normalized.Length -lt 10) { return $false }

    foreach ($frag in $script:ProtectedPathFragments) {
        if ($normalized.IndexOf($frag, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            return $false
        }
    }

    # 僅允許已知安全暫存/快取目錄
    $allowedPatterns = @(
        '\\AppData\\Local\\Temp($|\\)',
        '\\Windows\\Temp($|\\)',
        '\\Windows\\SoftwareDistribution\\Download($|\\)',
        '\\AppData\\Local\\Microsoft\\Windows\\INetCache($|\\)',
        '\\AppData\\Local\\D3DSCache($|\\)',
        '\\AppData\\Local\\NVIDIA\\DXCache($|\\)',
        '\\AppData\\Local\\AMD\\DxCache($|\\)',
        '\\User Data\\[^\\]+\\Cache($|\\)',
        '\\User Data\\[^\\]+\\Code Cache($|\\)',
        '\\User Data\\[^\\]+\\GPUCache($|\\)',
        '\\User Data\\ShaderCache($|\\)',
        '\\User Data\\GrShaderCache($|\\)'
    )
    foreach ($rx in $allowedPatterns) {
        if ($normalized -match $rx) {
            return $true
        }
    }
    return $false
}

# ============================================================================
# Registry 安全讀寫與匯出
# ============================================================================

function Get-RegistryValueSafe {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name
    )
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $null }
        $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
        if ($null -eq $item) { return $null }
        return $item.$Name
    } catch {
        return $null
    }
}

function Set-RegistryValueSafe {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Value,
        [ValidateSet("String", "ExpandString", "Binary", "DWord", "MultiString", "QWord")]
        [string]$Type = "DWord",
        [switch]$WhatIfMode
    )
    if (Test-IsProtectedSystemItem -Name $Name -CommandOrPath $Path) {
        throw "安全紅線攔截：禁止修改受保護的系統/安全登錄機碼 ($Path -> $Name)"
    }
    if ($WhatIfMode) {
        Write-Info "[預覽] Registry 設定: $Path -> $Name = $Value ($Type)"
        return
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

function Remove-RegistryValueSafe {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Name,
        [switch]$WhatIfMode
    )
    if (Test-IsProtectedSystemItem -Name $Name -CommandOrPath $Path) {
        throw "安全紅線攔截：禁止移除受保護的系統/安全登錄機碼 ($Path -> $Name)"
    }
    if ($WhatIfMode) {
        Write-Info "[預覽] Registry 移除: $Path -> $Name"
        return
    }
    if (Test-Path -LiteralPath $Path) {
        Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
    }
}

function Convert-PsRegPathToRegExe {
    param([string]$PsPath)
    return $PsPath -replace '^HKLM:\\', 'HKLM\' -replace '^HKCU:\\', 'HKCU\' -replace '^HKCR:\\', 'HKCR\' -replace '^HKU:\\', 'HKU\'
}

function Export-RegistryKeySafe {
    param(
        [Parameter(Mandatory = $true)][string]$PsPath,
        [Parameter(Mandatory = $true)][string]$OutputFile
    )
    try {
        if (-not (Test-Path -LiteralPath $PsPath)) { return $false }
        $regPath = Convert-PsRegPathToRegExe -PsPath $PsPath
        $null = & reg.exe export $regPath $OutputFile /y 2>$null
        return ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $OutputFile))
    } catch {
        return $false
    }
}

# ============================================================================
# 機型與 CPU 架構自動偵測（桌機/筆電、AMD X3D、Intel 大小核）
# ============================================================================

function Get-HardwareProfile {
    $deviceType = "Desktop"
    $hasBattery = $false
    $chassisType = 0
    try {
        $bat = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
        if ($bat.Count -gt 0) { $hasBattery = $true }
    } catch {}
    try {
        $enc = Get-CimInstance -ClassName Win32_SystemEnclosure -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($enc -and $enc.ChassisTypes) {
            $chassisType = [int](@($enc.ChassisTypes)[0])
        }
    } catch {}

    # Portable / Laptop / Notebook / Tablet / Convertible chassis codes
    $laptopCodes = @(8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32)
    if ($hasBattery -or ($laptopCodes -contains $chassisType)) {
        $deviceType = "Laptop"
    }

    $cpuName = "Unknown CPU"
    $cores = 0
    $logical = 0
    $maxClock = 0
    try {
        $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | Select-Object -First 1
        if ($cpu) {
            $cpuName = ($cpu.Name -replace '\s+', ' ').Trim()
            $cores = [int]$cpu.NumberOfCores
            $logical = [int]$cpu.NumberOfLogicalProcessors
            $maxClock = [int]$cpu.MaxClockSpeed
        }
    } catch {
        $regCpu = Get-RegistryValueSafe -Path "HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0" -Name "ProcessorNameString"
        if ($regCpu) { $cpuName = ($regCpu -replace '\s+', ' ').Trim() }
        $logical = [System.Environment]::ProcessorCount
    }

    $cpuVendor = "Other"
    if ($cpuName -match 'AMD|Ryzen|Threadripper|EPYC') { $cpuVendor = "AMD" }
    elseif ($cpuName -match 'Intel|Core|Xeon|Pentium') { $cpuVendor = "Intel" }

    $isAmdX3D = ($cpuVendor -eq "AMD" -and $cpuName -match 'X3D')
    $isIntelHybrid = ($cpuVendor -eq "Intel" -and ($cpuName -match '1[2-4]\d{3}' -or $cpuName -match 'Ultra'))

    $notes = New-Object System.Collections.Generic.List[string]
    if ($deviceType -eq "Laptop") {
        $notes.Add("偵測為筆記型電腦：預設保留電池省電、休眠與 USB 省電保護，避免續航大幅下降。")
    } else {
        $notes.Add("偵測為桌上型電腦：可安全套用高效能/低延遲電源與 USB 不休眠策略。")
    }
    if ($isAmdX3D) {
        $notes.Add("偵測到 AMD X3D 處理器：官方建議維持「平衡」電源計畫並保留 Xbox Game Bar / AMD 晶片組驅動，以確保 3D V-Cache 核心調度正常。")
    } elseif ($isIntelHybrid) {
        $notes.Add("偵測到 Intel 大小核架構：建議維持 Windows 內建排程器預設，避免停用核心停車或強制鎖頻造成能效異常。")
    }

    return [PSCustomObject]@{
        DeviceType        = $deviceType
        HasBattery        = $hasBattery
        ChassisType       = $chassisType
        CpuVendor         = $cpuVendor
        CpuName           = $cpuName
        Cores             = $cores
        LogicalProcessors = $logical
        MaxClockMHz       = $maxClock
        IsAmdX3D          = $isAmdX3D
        IsIntelHybrid     = $isIntelHybrid
        AdaptationNotes   = $notes.ToArray()
    }
}

# ============================================================================
# 自動快照備份與單次還原腳本產生
# ============================================================================

function New-OptimizerBackup {
    param(
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$Description,
        [Parameter(Mandatory = $true)][hashtable]$Data,
        [string[]]$RegistryKeys = @()
    )
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $backupRoot = Get-PCOptimizerBackupDir
    $folderName = "${stamp}_${Module}"
    $backupDir = Join-Path $backupRoot $folderName
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null

    $exportedRegs = New-Object System.Collections.Generic.List[string]
    $idx = 0
    foreach ($rk in $RegistryKeys) {
        if ([string]::IsNullOrWhiteSpace($rk)) { continue }
        $idx++
        $regFileName = "reg_${idx}.reg"
        $regOut = Join-Path $backupDir $regFileName
        if (Export-RegistryKeySafe -PsPath $rk -OutputFile $regOut) {
            $exportedRegs.Add($regFileName)
        }
    }

    $snapshot = [ordered]@{
        SchemaVersion = "1.0"
        BackupId      = $folderName
        Timestamp     = (Get-Date).ToString("o")
        ComputerName  = $env:COMPUTERNAME
        UserName      = $env:USERNAME
        Module        = $Module
        Description   = $Description
        RegistryFiles = $exportedRegs.ToArray()
        Data          = $Data
    }

    $jsonPath = Join-Path $backupDir "snapshot.json"
    Write-Utf8File -Path $jsonPath -Content ($snapshot | ConvertTo-Json -Depth 10)

    # 產生對應的獨立一鍵還原腳本
    $restoreScriptPath = Join-Path $backupDir "Restore-ThisBackup.ps1"
    $restoreBody = @"
#Requires -Version 5.1
# 自動產生的單次還原腳本 — 對應備份: $folderName
`$root = Split-Path -Parent (Split-Path -Parent `$PSScriptRoot)
`$restoreTool = Join-Path `$root "scripts\Restore-Backup.ps1"
& `$restoreTool -BackupId "$folderName"
"@
    Write-Utf8File -Path $restoreScriptPath -Content $restoreBody -WithBom

    Write-Ok "已建立自動備份快照: $folderName"
    return [PSCustomObject]@{
        BackupId     = $folderName
        BackupDir    = $backupDir
        SnapshotPath = $jsonPath
        RestoreScript = $restoreScriptPath
    }
}

function Get-OptimizerBackups {
    $backupRoot = Get-PCOptimizerBackupDir
    $results = New-Object System.Collections.Generic.List[object]
    $dirs = Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
    foreach ($d in $dirs) {
        $snapFile = Join-Path $d.FullName "snapshot.json"
        if (Test-Path -LiteralPath $snapFile) {
            try {
                $obj = Get-Content -LiteralPath $snapFile -Raw -Encoding UTF8 | ConvertFrom-Json
                $results.Add([PSCustomObject]@{
                    BackupId    = $obj.BackupId
                    Timestamp   = $obj.Timestamp
                    Module      = $obj.Module
                    Description = $obj.Description
                    BackupDir   = $d.FullName
                    Snapshot    = $obj
                })
            } catch {}
        }
    }
    return $results.ToArray()
}

# ============================================================================
# 網路連通性看門狗（用於網路調整後自動驗證與斷網回滾）
# ============================================================================

function Test-NetworkConnectivity {
    param(
        [int]$TimeoutMs = 2000
    )
    $gatewayOk = $false
    $externalPingOk = $false
    $dnsOk = $false

    try {
        $route = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue |
            Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
        if ($route -and $route.NextHop -and $route.NextHop -ne "0.0.0.0") {
            $ping = New-Object System.Net.NetworkInformation.Ping
            $reply = $ping.Send($route.NextHop, $TimeoutMs)
            if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                $gatewayOk = $true
            }
            $ping.Dispose()
        }
    } catch {}

    foreach ($ip in @("1.1.1.1", "8.8.8.8")) {
        try {
            $ping = New-Object System.Net.NetworkInformation.Ping
            $reply = $ping.Send($ip, $TimeoutMs)
            $ping.Dispose()
            if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                $externalPingOk = $true
                break
            }
        } catch {}
    }

    foreach ($hostName in @("www.msftconnecttest.com", "cloudflare.com")) {
        try {
            $res = [System.Net.Dns]::GetHostAddresses($hostName)
            if ($res -and $res.Count -gt 0) {
                $dnsOk = $true
                break
            }
        } catch {}
    }

    return [PSCustomObject]@{
        IsConnected    = ($externalPingOk -and $dnsOk)
        GatewayOk      = $gatewayOk
        ExternalPingOk = $externalPingOk
        DnsOk          = $dnsOk
    }
}

function Get-PrimaryNetworkAdapter {
    try {
        $route = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue |
            Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
        if ($route) {
            $adapter = Get-NetAdapter -InterfaceIndex $route.InterfaceIndex -ErrorAction SilentlyContinue
            if ($adapter) { return $adapter }
        }
        return (Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq "Up" } | Select-Object -First 1)
    } catch {
        return $null
    }
}
