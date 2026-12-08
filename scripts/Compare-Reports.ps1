#Requires -Version 5.1
<#
.SYNOPSIS
    優化前後實測數值對比工具 (Compare-Reports.ps1)
.DESCRIPTION
    比對兩份 Diagnose-System.ps1 產出的 JSON 報告（預設自動選取 reports/ 中
    最早與最新或最近兩份報告），輸出前後差異對照表並另存 Markdown 對比報告。
#>
[CmdletBinding()]
param(
    [string]$BeforeJson = "",
    [string]$AfterJson = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $PSScriptRoot) "lib\Common.ps1")

Write-Banner "PC-Optimizer — 優化前後實測數值對比" "自動比對診斷報告 JSON 指標變化"

$reportDir = Get-PCOptimizerReportDir
if ([string]::IsNullOrWhiteSpace($BeforeJson) -or [string]::IsNullOrWhiteSpace($AfterJson)) {
    $jsons = @(Get-ChildItem -LiteralPath $reportDir -Filter "PCReport_*.json" -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($jsons.Count -lt 2) {
        Write-Warn "reports/ 目錄中至少需要 2 份 PCReport_*.json 才能進行前後對比（目前僅有 $($jsons.Count) 份）。"
        Write-Info "請先執行一次唯讀診斷 -> 套用選定優化 -> 再執行一次唯讀診斷。"
        exit 0
    }
    $BeforeJson = $jsons[$jsons.Count - 2].FullName
    $AfterJson  = $jsons[$jsons.Count - 1].FullName
}

$before = Get-Content -LiteralPath $BeforeJson -Raw -Encoding UTF8 | ConvertFrom-Json
$after  = Get-Content -LiteralPath $AfterJson -Raw -Encoding UTF8 | ConvertFrom-Json

Write-Info "優化前報告: $(Split-Path -Leaf $BeforeJson) ($($before.Timestamp))"
Write-Info "優化後報告: $(Split-Path -Leaf $AfterJson) ($($after.Timestamp))"

$rows = @(
    [PSCustomObject]@{ Metric = "綜合健康評分";           Before = "$($before.HealthScore) / 100";                        After = "$($after.HealthScore) / 100";                        Delta = ("{0:+0;-0;0} 分" -f ([int]$after.HealthScore - [int]$before.HealthScore)) },
    [PSCustomObject]@{ Metric = "記憶體使用率";           Before = "$($before.Dimensions.Hardware.RamUsedPercent)%";      After = "$($after.Dimensions.Hardware.RamUsedPercent)%";      Delta = ("{0:+0;-0;0}%" -f ([int]$after.Dimensions.Hardware.RamUsedPercent - [int]$before.Dimensions.Hardware.RamUsedPercent)) },
    [PSCustomObject]@{ Metric = "空載 Ping 延遲";         Before = "$($before.Dimensions.Network.IdlePingMs) ms";         After = "$($after.Dimensions.Network.IdlePingMs) ms";         Delta = ("{0:+0.0;-0.0;0.0} ms" -f ([double]$after.Dimensions.Network.IdlePingMs - [double]$before.Dimensions.Network.IdlePingMs)) },
    [PSCustomObject]@{ Metric = "空載抖動 (Jitter)";      Before = "$($before.Dimensions.Network.IdleJitterMs) ms";       After = "$($after.Dimensions.Network.IdleJitterMs) ms";       Delta = ("{0:+0.0;-0.0;0.0} ms" -f ([double]$after.Dimensions.Network.IdleJitterMs - [double]$before.Dimensions.Network.IdleJitterMs)) },
    [PSCustomObject]@{ Metric = "瀏覽器總記憶體佔用";     Before = $before.Dimensions.Browser.TotalProcessMemoryText;     After = $after.Dimensions.Browser.TotalProcessMemoryText;     Delta = Format-Bytes ([math]::Abs([double]$after.Dimensions.Browser.TotalProcessMemoryBytes - [double]$before.Dimensions.Browser.TotalProcessMemoryBytes)) },
    [PSCustomObject]@{ Metric = "瀏覽器可清快取";         Before = $before.Dimensions.Browser.TotalCleanableCacheText;    After = $after.Dimensions.Browser.TotalCleanableCacheText;    Delta = Format-Bytes ([math]::Abs([double]$after.Dimensions.Browser.TotalCleanableCacheBytes - [double]$before.Dimensions.Browser.TotalCleanableCacheBytes)) },
    [PSCustomObject]@{ Metric = "USB 選擇性暫停";         Before = $before.Dimensions.InputLatency.UsbSelectiveSuspendState; After = $after.Dimensions.InputLatency.UsbSelectiveSuspendState; Delta = "-" },
    [PSCustomObject]@{ Metric = "開機啟動項總數";         Before = "$($before.Dimensions.Startup.StartupTotal) 項";       After = "$($after.Dimensions.Startup.StartupTotal) 項";       Delta = ("{0:+0;-0;0} 項" -f ([int]$after.Dimensions.Startup.StartupTotal - [int]$before.Dimensions.Startup.StartupTotal)) },
    [PSCustomObject]@{ Metric = "可清系統暫存總計";       Before = $before.Dimensions.Storage.TotalCleanableText;         After = $after.Dimensions.Storage.TotalCleanableText;         Delta = Format-Bytes ([math]::Abs([double]$after.Dimensions.Storage.TotalCleanableBytes - [double]$before.Dimensions.Storage.TotalCleanableBytes)) }
)

Write-Host ""
Write-Host ("{0,-22} {1,-22} {2,-22} {3}" -f "指標項目", "優化前", "優化後", "變化") -ForegroundColor Cyan
Write-Host ("-" * 84) -ForegroundColor DarkGray
foreach ($r in $rows) {
    Write-Host ("{0,-22} {1,-22} {2,-22} {3}" -f $r.Metric, $r.Before, $r.After, $r.Delta)
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("# PC-Optimizer 優化前後實測對比報告")
[void]$sb.AppendLine("")
[void]$sb.AppendLine("- **優化前**: $(Split-Path -Leaf $BeforeJson) ($($before.Timestamp))")
[void]$sb.AppendLine("- **優化後**: $(Split-Path -Leaf $AfterJson) ($($after.Timestamp))")
[void]$sb.AppendLine("")
[void]$sb.AppendLine("| 指標項目 | 優化前 | 優化後 | 變化 |")
[void]$sb.AppendLine("| :--- | :--- | :--- | :--- |")
foreach ($r in $rows) {
    [void]$sb.AppendLine("| $($r.Metric) | $($r.Before) | $($r.After) | $($r.Delta) |")
}
$outPath = Join-Path $reportDir ("Comparison_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".md")
Write-Utf8File -Path $outPath -Content $sb.ToString()
Write-Ok "已輸出對比報告: $outPath"
