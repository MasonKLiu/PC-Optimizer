# PC-Optimizer — Windows 6 維度安全診斷與模組化最佳化工具箱

一套**零外部依賴（純 Windows PowerShell 5.1+ / .NET 原生 API）**、專為一般使用者設計的安全版 Windows 診斷、分項最佳化與一鍵還原工具箱。

## 核心特色與安全紅線

- **純唯讀第一階段診斷 (`Diagnose-System.ps1`)**：涵蓋 6 大維度（硬體與系統、網路與 Bufferbloat、瀏覽器 Chrome/Edge、輸入與卡頓、開機與背景、儲存與記憶體），輸出 **HTML 互動儀表板 + Markdown + JSON** 三種報告，並將建議分為 **無風險 / 需確認 / 建議手動**。
- **硬體自動適配**：自動辨識 **桌上型電腦 / 筆記型電腦** 與 **AMD X3D / Intel 大小核**，避免誤套不適合的電源或疊加層設定。
- **程式層級安全紅線**：
  - 嚴禁關閉 Windows Defender、Windows Update、Firewall 或核心系統服務。
  - 嚴禁刪除個人資料夾（Documents / Desktop / Downloads 等）與瀏覽器登入態（Cookies / Login Data / Bookmarks / History）。
- **修改前自動備份 + 斷網自動回滾**：
  - 所有優化模組皆支援 **`-WhatIfMode` 唯讀預覽**。
  - 實際套用前自動在 `backups/<時間戳>_<模組>/` 建立 JSON 快照、`.reg` 匯出檔與獨立 `Restore-ThisBackup.ps1`。
  - 網路優化套用後內建連通性看門狗，偵測到異常斷網立即自動回滾。
- **前後實測對比 (`Compare-Reports.ps1`)**：直接比對優化前/後兩份 JSON 報告，輸出數值變化對照表。

---

## 目錄結構

```text
PC-Optimizer/
├── PCOptimizer.bat                  # 雙擊啟動（自動請求系統管理員提權）
├── PCOptimizer.ps1                  # 互動式中文總控台（支援逐項選擇與預覽）
├── lib/
│   ├── Common.ps1                   # 共用引擎：機型/X3D 偵測、安全紅線守衛、備份與看門狗
│   └── ReportBuilder.ps1            # HTML 儀表板 / Markdown / JSON 報告產生器
├── scripts/
│   ├── Diagnose-System.ps1          # 【純唯讀】6 維度全面診斷與分級建議報告
│   ├── Optimize-SystemPower.ps1     # 【模組 1】電源計畫安全適配（桌機/筆電/AMD X3D）
│   ├── Optimize-Network.ps1         # 【模組 2】DNS / TCP / 網卡調校 + 斷網自動回滾
│   ├── Optimize-Browser.ps1         # 【模組 3】Chrome/Edge 安全快取、記憶體節省與背景控制
│   ├── Optimize-InputLatency.ps1    # 【模組 4】USB 選擇性暫停、Game DVR 與滑鼠加速
│   ├── Optimize-Startup.ps1         # 【模組 5】開機啟動項盤點與逐項停用
│   ├── Optimize-Storage.ps1         # 【模組 6】安全暫存清理與桌機休眠檔管理
│   ├── Compare-Reports.ps1          # 【前後對比】優化前後實測數值比對
│   └── Restore-Backup.ps1           # 【安全還原】任一快照一鍵還原
├── reports/                         # 診斷報告與前後對比輸出目錄
├── backups/                         # 自動備份快照目錄
└── tests/
    └── Test-PCOptimizer.ps1         # 語法、紅線守衛、預覽模式與報告產生自動化測試
```

---

## 快速開始

### 方式一：互動式選單（最推薦）
直接雙擊 `PCOptimizer.bat`，或在 PowerShell 中執行：
```powershell
.\PCOptimizer.ps1
```

### 方式二：個別觸發指定模組（CLI）

#### 1. 第一階段：純唯讀診斷
```powershell
# 完整 6 維度掃描（含負載延遲 Bufferbloat）並開啟 HTML 儀表板
.\scripts\Diagnose-System.ps1 -OpenReport

# 快速掃描（略過負載下載測試）
.\scripts\Diagnose-System.ps1 -Quick -OpenReport
```

#### 2. 個別選擇想優化的模組（皆建議先加 `-WhatIfMode` 預覽）
```powershell
# 模組 1：依桌機/筆電/AMD X3D 自動適配電源計畫
.\scripts\Optimize-SystemPower.ps1 -AutoAdapt -WhatIfMode

# 模組 2：僅切換 DNS 或同時調校 TCP/網卡（含斷網自動回滾）
.\scripts\Optimize-Network.ps1 -SetDns 1.1.1.1 -TuneTcp -WhatIfMode

# 模組 3：僅清理瀏覽器安全快取 + 開啟記憶體節省器（不動 Cookie/登入）
.\scripts\Optimize-Browser.ps1 -CleanCache -EnableMemorySaver -DisableBackgroundMode -WhatIfMode

# 模組 4：停用 USB 選擇性暫停與背景遊戲錄製
.\scripts\Optimize-InputLatency.ps1 -DisableUsbSuspend -DisableGameDvr -WhatIfMode

# 模組 5：檢視或互動式逐項挑選停用開機項
.\scripts\Optimize-Startup.ps1 -ListOnly
.\scripts\Optimize-Startup.ps1 -Interactive

# 模組 6：清理安全系統暫存檔
.\scripts\Optimize-Storage.ps1 -CleanTemp -WhatIfMode
```

#### 3. 優化前後實測對比
```powershell
.\scripts\Compare-Reports.ps1
```

---

## 完整還原步驟

### 自動一鍵還原（推薦）
```powershell
# 查看所有備份快照
.\scripts\Restore-Backup.ps1 -List

# 還原最近一次備份
.\scripts\Restore-Backup.ps1 -Latest

# 還原指定快照
.\scripts\Restore-Backup.ps1 -BackupId 20261208_153000_Network
```
或直接執行任意備份資料夾內的獨立腳本：`backups\<BackupId>\Restore-ThisBackup.ps1`。

### 手動還原備忘
- **電源計畫**：`powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e`（切回平衡）
- **DNS**：於「設定 -> 網路和網際網路」切回自動 (DHCP)，或執行 `.\scripts\Optimize-Network.ps1 -SetDns DHCP`
- **瀏覽器 Policy**：刪除 `HKCU:\Software\Policies\Google\Chrome` 或 `HKCU:\Software\Policies\Microsoft\Edge` 下對應數值並重開瀏覽器
- **休眠檔**：以系統管理員執行 `powercfg /hibernate on`
- **登錄檔**：直接雙擊 `backups\<BackupId>\reg_*.reg` 匯入原始備份
