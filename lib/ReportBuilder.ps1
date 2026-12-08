#Requires -Version 5.1
<#
.SYNOPSIS
    PC-Optimizer 報告產生器 (ReportBuilder.ps1)
.DESCRIPTION
    將 6 維度唯讀診斷資料輸出為三種格式：
    - JSON：完整結構化數據（供前後實測比對）
    - Markdown：純文字分級報告（無風險 / 需確認 / 建議手動）
    - HTML：深色互動儀表板（健康分數圓環、風險分級篩選、一鍵複製優化指令）
#>

Set-StrictMode -Version Latest

function Export-DiagnosticReports {
    param(
        [Parameter(Mandatory = $true)]$Report,
        [string]$OutputDir = ""
    )
    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $OutputDir = Get-PCOptimizerReportDir
    }
    if (-not (Test-Path -LiteralPath $OutputDir)) {
        New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
    }

    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $baseName = "PCReport_$stamp"
    $jsonPath = Join-Path $OutputDir "$baseName.json"
    $mdPath = Join-Path $OutputDir "$baseName.md"
    $htmlPath = Join-Path $OutputDir "$baseName.html"

    # 1. JSON
    Write-Utf8File -Path $jsonPath -Content ($Report | ConvertTo-Json -Depth 10)

    # 2. Markdown
    $md = Build-MarkdownReport -Report $Report
    Write-Utf8File -Path $mdPath -Content $md

    # 3. HTML
    $html = Build-HtmlReport -Report $Report
    Write-Utf8File -Path $htmlPath -Content $html

    return [PSCustomObject]@{
        JsonPath = $jsonPath
        MdPath   = $mdPath
        HtmlPath = $htmlPath
    }
}

function Build-MarkdownReport {
    param($Report)

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("# Windows 全面診斷與最佳化檢驗報告 (第一階段唯讀掃描)")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("- **產生時間**: $($Report.Timestamp)")
    [void]$sb.AppendLine("- **電腦名稱**: $($Report.SystemInfo.ComputerName) | **作業系統**: $($Report.SystemInfo.OsCaption) ($($Report.SystemInfo.OsBuild))")
    [void]$sb.AppendLine("- **機型與架構**: $($Report.HardwareProfile.DeviceType) | CPU: $($Report.HardwareProfile.CpuName)")
    [void]$sb.AppendLine("- **綜合健康評分**: **$($Report.HealthScore) / 100** ($($Report.HealthGrade))")
    [void]$sb.AppendLine("- **掃描模式**: 純唯讀（未修改任何系統設定、未觸碰 Defender/Update/個人資料與 Cookie）")
    [void]$sb.AppendLine("")

    if (@($Report.HardwareProfile.AdaptationNotes).Count -gt 0) {
        [void]$sb.AppendLine("> **硬體適配提醒**：")
        foreach ($note in $Report.HardwareProfile.AdaptationNotes) {
            [void]$sb.AppendLine("> - $note")
        }
        [void]$sb.AppendLine("")
    }

    [void]$sb.AppendLine("## 1. 硬體與系統狀態")
    $hw = $Report.Dimensions.Hardware
    [void]$sb.AppendLine("- **CPU 負載**: $($hw.CpuLoadPercent)% | **記憶體使用**: $($hw.RamUsedGB) / $($hw.RamTotalGB) GB ($($hw.RamUsedPercent)%)")
    [void]$sb.AppendLine("- **目前電源計畫**: $($hw.ActivePowerPlan)")
    [void]$sb.AppendLine("- **顯示器**: $($hw.DisplaysSummary)")
    [void]$sb.AppendLine("- **GPU**: $($hw.GpuSummary)")
    [void]$sb.AppendLine("- **磁碟與 SMART**: $($hw.DisksSummary)")
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("## 2. 網路環境")
    $net = $Report.Dimensions.Network
    [void]$sb.AppendLine("- **主要連線**: $($net.AdapterName) ($($net.LinkSpeed)) | Wi-Fi 訊號: $($net.WifiSignal)")
    [void]$sb.AppendLine("- **空載 Ping / Jitter**: $($net.IdlePingMs) ms / $($net.IdleJitterMs) ms")
    [void]$sb.AppendLine("- **負載延遲波動 (Bufferbloat)**: $($net.BufferbloatSummary)")
    [void]$sb.AppendLine("- **目前 DNS / 實測最快 DNS**: $($net.CurrentDns) / $($net.FastestDns)")
    [void]$sb.AppendLine("- **背景活躍連線進程**: $($net.ActiveNetworkAppsSummary)")
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("## 3. 瀏覽器（Chrome / Edge）")
    $br = $Report.Dimensions.Browser
    [void]$sb.AppendLine("- **執行中總記憶體佔用**: $($br.TotalProcessMemoryText) (進程數: $($br.TotalProcessCount))")
    [void]$sb.AppendLine("- **可安全清理之快取總計**: $($br.TotalCleanableCacheText)（不含 Cookie 與登入態）")
    [void]$sb.AppendLine("- **偵測到的擴充數**: $($br.TotalExtensionCount) | **重複/高耗能擴充**: $($br.DuplicateOrHeavySummary)")
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("## 4. 輸入與卡頓")
    $inp = $Report.Dimensions.InputLatency
    [void]$sb.AppendLine("- **USB 選擇性暫停**: $($inp.UsbSelectiveSuspendState)")
    [void]$sb.AppendLine("- **偵測到的疊加層 / 鉤子常駐軟體**: $($inp.OverlayHookSummary)")
    [void]$sb.AppendLine("- **近 7 日 GPU 錯誤/TDR 日誌**: $($inp.GpuErrorCount) 筆")
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("## 5. 開機與背景")
    $st = $Report.Dimensions.Startup
    [void]$sb.AppendLine("- **盤點開機啟動項**: 總計 $($st.StartupTotal) 項（保留: $($st.KeepCount) / 需確認: $($st.ConfirmCount) / 建議停用: $($st.DisableCount)）")
    [void]$sb.AppendLine("- **非系統排程任務**: $($st.ThirdPartyTaskCount) 項")
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("## 6. 儲存與記憶體")
    $sto = $Report.Dimensions.Storage
    [void]$sb.AppendLine("- **可安全清理暫存與快取總計**: $($sto.TotalCleanableText)")
    [void]$sb.AppendLine("- **虛擬記憶體 (pagefile.sys)**: $($sto.PagefileSummary)")
    [void]$sb.AppendLine("- **休眠檔 (hiberfil.sys)**: $($sto.HiberfileSummary)")
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("## 分級最佳化建議清單")
    foreach ($tier in @("無風險", "需確認", "建議手動")) {
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("### [$tier]")
        $items = @($Report.Recommendations | Where-Object { $_.RiskTier -eq $tier })
        if ($items.Count -eq 0) {
            [void]$sb.AppendLine("- 無項目")
        } else {
            foreach ($rec in $items) {
                $cmdNote = if ($rec.Command) { " | 指令: ``$($rec.Command)``" } else { "" }
                [void]$sb.AppendLine("- **[$($rec.Dimension)] $($rec.Title)**：$($rec.Detail)$cmdNote")
            }
        }
    }

    return $sb.ToString()
}

function Build-HtmlReport {
    param($Report)

    $score = [int]$Report.HealthScore
    $scoreColor = if ($score -ge 80) { "#22c55e" } elseif ($score -ge 60) { "#f59e0b" } else { "#ef4444" }
    $circumference = 314.16
    $dashOffset = [math]::Round($circumference * (1 - ($score / 100.0)), 2)

    $notesHtml = ""
    foreach ($n in @($Report.HardwareProfile.AdaptationNotes)) {
        $notesHtml += "<li>$(ConvertTo-HtmlEncoded $n)</li>"
    }

    $recRows = New-Object System.Text.StringBuilder
    foreach ($rec in @($Report.Recommendations)) {
        $tierClass = switch ($rec.RiskTier) {
            "無風險" { "tier-safe" }
            "需確認" { "tier-confirm" }
            default { "tier-manual" }
        }
        $cmdHtml = if ($rec.Command) { "<code class='cmd'>$(ConvertTo-HtmlEncoded $rec.Command)</code>" } else { "<span class='muted'>手動操作</span>" }
        [void]$recRows.AppendLine("<tr data-tier='$(ConvertTo-HtmlEncoded $rec.RiskTier)'><td><span class='badge $tierClass'>$(ConvertTo-HtmlEncoded $rec.RiskTier)</span></td><td>$(ConvertTo-HtmlEncoded $rec.Dimension)</td><td><strong>$(ConvertTo-HtmlEncoded $rec.Title)</strong><div class='sub'>$(ConvertTo-HtmlEncoded $rec.Detail)</div></td><td>$cmdHtml</td></tr>")
    }

    $hw = $Report.Dimensions.Hardware
    $net = $Report.Dimensions.Network
    $br = $Report.Dimensions.Browser
    $inp = $Report.Dimensions.InputLatency
    $st = $Report.Dimensions.Startup
    $sto = $Report.Dimensions.Storage

    $x3dBadge = if ($Report.HardwareProfile.IsAmdX3D) { "<span class='pill pill-warn'>AMD X3D 模式保護</span>" } else { "" }

    return @"
<!DOCTYPE html>
<html lang="zh-Hant">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>PC-Optimizer 診斷報告 — $(ConvertTo-HtmlEncoded $Report.SystemInfo.ComputerName)</title>
<style>
  :root { --bg:#0f172a; --card:#1e293b; --border:#334155; --text:#e2e8f0; --muted:#94a3b8; --accent:#38bdf8; }
  * { box-sizing:border-box; }
  body { margin:0; font-family:"Segoe UI","Microsoft JhengHei",sans-serif; background:var(--bg); color:var(--text); line-height:1.55; }
  .wrap { max-width:1180px; margin:0 auto; padding:28px 20px 60px; }
  .hero { display:flex; flex-wrap:wrap; gap:24px; align-items:center; justify-content:space-between; background:var(--card); border:1px solid var(--border); border-radius:16px; padding:24px; margin-bottom:20px; }
  .hero h1 { margin:0 0 8px; font-size:24px; }
  .meta { color:var(--muted); font-size:13px; }
  .pills { display:flex; flex-wrap:wrap; gap:8px; margin-top:10px; }
  .pill { font-size:12px; padding:3px 10px; border-radius:999px; background:#0ea5e922; color:#7dd3fc; border:1px solid #0ea5e955; }
  .pill-safe { background:#22c55e22; color:#86efac; border-color:#22c55e55; }
  .pill-warn { background:#f59e0b22; color:#fcd34d; border-color:#f59e0b55; }
  .ring { position:relative; width:124px; height:124px; flex:0 0 124px; }
  .ring svg { transform:rotate(-90deg); }
  .ring-val { position:absolute; inset:0; display:flex; flex-direction:column; align-items:center; justify-content:center; }
  .ring-val strong { font-size:30px; color:$scoreColor; }
  .ring-val span { font-size:12px; color:var(--muted); }
  .notice { background:#172554; border:1px solid #1d4ed8; border-radius:12px; padding:14px 18px; margin-bottom:20px; font-size:13px; }
  .notice ul { margin:6px 0 0 18px; padding:0; }
  .grid { display:grid; grid-template-columns:repeat(auto-fit,minmax(340px,1fr)); gap:16px; margin-bottom:24px; }
  .card { background:var(--card); border:1px solid var(--border); border-radius:14px; padding:18px; }
  .card h2 { margin:0 0 12px; font-size:16px; color:var(--accent); border-bottom:1px solid var(--border); padding-bottom:8px; }
  .kv { display:flex; justify-content:space-between; gap:12px; padding:6px 0; border-bottom:1px dashed #33415588; font-size:13px; }
  .kv:last-child { border-bottom:none; }
  .kv span:first-child { color:var(--muted); flex:0 0 auto; }
  .kv span:last-child { text-align:right; word-break:break-word; }
  .panel { background:var(--card); border:1px solid var(--border); border-radius:14px; padding:20px; }
  .filters { display:flex; gap:8px; flex-wrap:wrap; margin-bottom:14px; }
  .btn { background:#0f172a; color:var(--text); border:1px solid var(--border); border-radius:8px; padding:6px 12px; cursor:pointer; font-size:13px; }
  .btn.active { background:#0284c7; border-color:#38bdf8; }
  table { width:100%; border-collapse:collapse; font-size:13px; }
  th, td { text-align:left; padding:10px 12px; border-bottom:1px solid var(--border); vertical-align:top; }
  th { color:var(--muted); font-weight:600; }
  .sub { color:var(--muted); font-size:12px; margin-top:3px; }
  .badge { display:inline-block; padding:2px 9px; border-radius:999px; font-size:12px; font-weight:600; white-space:nowrap; }
  .tier-safe { background:#22c55e22; color:#86efac; border:1px solid #22c55e55; }
  .tier-confirm { background:#f59e0b22; color:#fcd34d; border:1px solid #f59e0b55; }
  .tier-manual { background:#a855f722; color:#d8b4fe; border:1px solid #a855f755; }
  .cmd { background:#0f172a; color:#7dd3fc; padding:3px 6px; border-radius:6px; font-family:Consolas,monospace; font-size:12px; display:inline-block; }
  .muted { color:var(--muted); }
</style>
</head>
<body>
<div class="wrap">
  <div class="hero">
    <div>
      <h1>Windows 6 維度安全診斷報告</h1>
      <div class="meta">電腦: $(ConvertTo-HtmlEncoded $Report.SystemInfo.ComputerName) | $(ConvertTo-HtmlEncoded $Report.SystemInfo.OsCaption) | 時間: $(ConvertTo-HtmlEncoded $Report.Timestamp)</div>
      <div class="pills">
        <span class="pill">機型: $(ConvertTo-HtmlEncoded $Report.HardwareProfile.DeviceType)</span>
        <span class="pill">CPU: $(ConvertTo-HtmlEncoded $Report.HardwareProfile.CpuName)</span>
        <span class="pill pill-safe">純唯讀掃描 · 安全紅線鎖定</span>
        $x3dBadge
      </div>
    </div>
    <div class="ring">
      <svg width="124" height="124" viewBox="0 0 120 120">
        <circle cx="60" cy="60" r="50" fill="none" stroke="#334155" stroke-width="10" />
        <circle cx="60" cy="60" r="50" fill="none" stroke="$scoreColor" stroke-width="10" stroke-linecap="round"
                stroke-dasharray="$circumference" stroke-dashoffset="$dashOffset" />
      </svg>
      <div class="ring-val"><strong>$score</strong><span>$(ConvertTo-HtmlEncoded $Report.HealthGrade)</span></div>
    </div>
  </div>

  <div class="notice">
    <strong>硬體與架構安全適配說明</strong>
    <ul>$notesHtml</ul>
  </div>

  <div class="grid">
    <div class="card">
      <h2>1. 硬體與系統狀態</h2>
      <div class="kv"><span>CPU / RAM 使用率</span><span>$($hw.CpuLoadPercent)% / $($hw.RamUsedPercent)% ($($hw.RamUsedGB)/$($hw.RamTotalGB) GB)</span></div>
      <div class="kv"><span>目前電源計畫</span><span>$(ConvertTo-HtmlEncoded $hw.ActivePowerPlan)</span></div>
      <div class="kv"><span>顯示器更新率</span><span>$(ConvertTo-HtmlEncoded $hw.DisplaysSummary)</span></div>
      <div class="kv"><span>GPU</span><span>$(ConvertTo-HtmlEncoded $hw.GpuSummary)</span></div>
      <div class="kv"><span>磁碟與 SMART</span><span>$(ConvertTo-HtmlEncoded $hw.DisksSummary)</span></div>
    </div>
    <div class="card">
      <h2>2. 網路環境</h2>
      <div class="kv"><span>主要連線 / 速率</span><span>$(ConvertTo-HtmlEncoded $net.AdapterName) ($($net.LinkSpeed))</span></div>
      <div class="kv"><span>Wi-Fi 訊號</span><span>$(ConvertTo-HtmlEncoded $net.WifiSignal)</span></div>
      <div class="kv"><span>空載 Ping / Jitter</span><span>$($net.IdlePingMs) ms / $($net.IdleJitterMs) ms</span></div>
      <div class="kv"><span>負載延遲 (Bufferbloat)</span><span>$(ConvertTo-HtmlEncoded $net.BufferbloatSummary)</span></div>
      <div class="kv"><span>目前 / 最快 DNS</span><span>$(ConvertTo-HtmlEncoded $net.CurrentDns) / $(ConvertTo-HtmlEncoded $net.FastestDns)</span></div>
    </div>
    <div class="card">
      <h2>3. 瀏覽器（Chrome / Edge）</h2>
      <div class="kv"><span>記憶體總佔用</span><span>$(ConvertTo-HtmlEncoded $br.TotalProcessMemoryText) ($($br.TotalProcessCount) 進程)</span></div>
      <div class="kv"><span>可安全清理快取</span><span>$(ConvertTo-HtmlEncoded $br.TotalCleanableCacheText)</span></div>
      <div class="kv"><span>擴充總數</span><span>$($br.TotalExtensionCount) 個</span></div>
      <div class="kv"><span>重複/高耗能擴充</span><span>$(ConvertTo-HtmlEncoded $br.DuplicateOrHeavySummary)</span></div>
    </div>
    <div class="card">
      <h2>4. 輸入與卡頓</h2>
      <div class="kv"><span>USB 選擇性暫停</span><span>$(ConvertTo-HtmlEncoded $inp.UsbSelectiveSuspendState)</span></div>
      <div class="kv"><span>疊加層 / 鉤子常駐</span><span>$(ConvertTo-HtmlEncoded $inp.OverlayHookSummary)</span></div>
      <div class="kv"><span>近 7 日 GPU TDR 錯誤</span><span>$($inp.GpuErrorCount) 筆</span></div>
    </div>
    <div class="card">
      <h2>5. 開機與背景</h2>
      <div class="kv"><span>啟動項目總數</span><span>$($st.StartupTotal) 項</span></div>
      <div class="kv"><span>分類統計</span><span>保留 $($st.KeepCount) · 需確認 $($st.ConfirmCount) · 建議停用 $($st.DisableCount)</span></div>
      <div class="kv"><span>非系統排程任務</span><span>$($st.ThirdPartyTaskCount) 項</span></div>
    </div>
    <div class="card">
      <h2>6. 儲存與記憶體</h2>
      <div class="kv"><span>可安全清理暫存</span><span>$(ConvertTo-HtmlEncoded $sto.TotalCleanableText)</span></div>
      <div class="kv"><span>分頁檔 (pagefile)</span><span>$(ConvertTo-HtmlEncoded $sto.PagefileSummary)</span></div>
      <div class="kv"><span>休眠檔 (hiberfil)</span><span>$(ConvertTo-HtmlEncoded $sto.HiberfileSummary)</span></div>
    </div>
  </div>

  <div class="panel">
    <h2 style="margin:0 0 12px;color:#38bdf8;">分級最佳化建議清單</h2>
    <div class="filters">
      <button class="btn active" onclick="filterTier('ALL', this)">全部</button>
      <button class="btn" onclick="filterTier('無風險', this)">無風險</button>
      <button class="btn" onclick="filterTier('需確認', this)">需確認</button>
      <button class="btn" onclick="filterTier('建議手動', this)">建議手動</button>
    </div>
    <table>
      <thead><tr><th>風險分級</th><th>維度</th><th>項目與說明</th><th>對應優化指令</th></tr></thead>
      <tbody id="recBody">$recRows</tbody>
    </table>
  </div>
</div>
<script>
function filterTier(tier, btn) {
  document.querySelectorAll('.filters .btn').forEach(b => b.classList.remove('active'));
  btn.classList.add('active');
  document.querySelectorAll('#recBody tr').forEach(tr => {
    tr.style.display = (tier === 'ALL' || tr.dataset.tier === tier) ? '' : 'none';
  });
}
</script>
</body>
</html>
"@
}
