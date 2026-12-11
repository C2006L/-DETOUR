# DETOUR 第一階段修改與驗收報告

日期為 2026-12-11。收尾分支為 `finalization`，工作樹為 `D:/GroupNewGame/detour-finalization`。修改範圍限於重炮濺射、模式準備時間、重型敵人血條與動態改道接入。

## Git 恢復點

- 修改前的 `pre-finalization-20261211` 標籤指向 V1.1.1 的 `cd3b71d6f4bb9877307b0c2993d7c3e864abbeae`，獨立工作樹從該標籤建立。
- 原工作樹留在 `v0.6.2-iteration`。操作前後的 Git 狀態、暫存差異與未暫存差異的雜湊一致。既有資產刪除與設定調整留在原工作樹。
- `D:/GroupNewGame/_detour_p1_recovery_20261211` 保存 `staged.patch`、`unstaged.patch` 和六份原有未追蹤文件的副本。標籤用於恢復已提交的基線，這份本機備份用於核對尚未提交的內容。

## 修改檔案與差異

| 檔案 | 依賴與實際差異 |
| --- | --- |
| [`detour_main.gd`](../scripts/detour_main.gd) | `DetourProjectile.impact()` 仍入口統一調用 `explode_at()`，用 XZ 的平方距離比較半徑，保留敵人列表快照與一次傷害結算。進場時讀取模式基礎準備時間，後續波次重用，原延長準備加值仍生效。建牆前先檢查佔用與受阻敵人的合法接入，成功提交後才更新各受影響敵人的路徑與賞金 |
| [`detour_config.gd`](../scripts/detour_config.gd) | 機甲及護盾機兵的 `bar_y` 由 1.05 調為 1.80，BOSS 由 1.75 調為 2.95。沿用既有血條材質、朝向與減血比例 |
| [`detour_enemy.gd`](../scripts/detour_enemy.gd) | 改道保留已走的路點，從當前格接入後續點列，重算自身路徑進度。核心到達仍由物理移動走到最後路點後觸發 |
| [`path_manager.gd`](../scripts/path_manager.gd) | 沿用四方向 AStar，查詢時可把預計建造的牆視為不可行格。從接入路徑與有效路線的共同尾段辨認賞金分支，共用段無法區分時沿用目前主路線 |
| [`finalization_phase1_test.gd`](../tests/finalization_phase1_test.gd) 及其 `.uid` | 四項可重跑回歸，支援 Godot 實際窗口、視口取樣和截圖 |
| [`run_tests.ps1`](../tests/run_tests.ps1)、[`v11_terrain_bounty_test.gd`](../tests/v11_terrain_bounty_test.gd) | 專項加入統一入口。在舊賞金測試中用正式 `setup()` 建立有中線路點的敵人，使斷言驗證真實改道 |

十張卡沿用現行效果。模式準備時間修復讓原卡的加值疊在正確的模式基礎時間上。敵人波表、敵人種類、炮塔、地圖及現有資產維持基線內容。

## 專項驗收

| 項目 | 測得結果 |
| --- | --- |
| 重炮 | 主目標只受 28 點傷害。半徑 1.4 格時，XZ 距離 1.399、與命中點垂直相差 6 的敵人受傷，距離 1.401 的敵人不受傷。另由實際建造的重炮鎖定、開火及飛行命中，兩個敵人各從 40 降到 12 |
| 三模式準備時間 | 標準、高壓、演練在開局與首波結束後分別為 12、10、8 秒。購買現有延長準備卡後，下一輪分別為 15、13、11 秒。選卡凍結倒數、跳過後自動開波、提前開波及既有獎勵均通過 |
| 機甲、護盾機兵、BOSS 血條 | 三者受傷後均顯示 75% 血量。實際窗口在血條中心附近取樣，依序得到 26、21、18 個可見填充色像素 |
| 動態改道 | 戰鬥中建牆後位置不跳變，剩餘路點在可通行格且四方向相鄰，改道敵人的賞金跟隨南線。兩隻接近核心的敵人保留當前路點。三隻敵人的到達信號各發一次，觸發位置均在核心路點 0.16 格內，核心生命由 10 降到 7。牆建在敵人身後時保留其可行的原路；再封前路會困住敵人時，正式網格、金額與路徑保持該次操作前的狀態 |

最終專項無頭執行為 **41 通過、0 失敗**。Godot 4.7.2 實際窗口執行為 **56 通過、0 失敗**，包含畫面斷言與七張截圖存檔檢查。Windows 以 1280×720、OpenGL 3.3 Compatibility、Intel Iris Xe 執行。也用正常遊戲入口單獨啟動，程序正常退出。窗口驗收以測試腳本驅動遊戲場景、炮塔、投射物和敵人物理移動。

窗口截圖：[重炮命中](screenshots/finalization_p1/cannon_splash.png) · [標準 12 秒](screenshots/finalization_p1/prep_standard.png) · [高壓 10 秒](screenshots/finalization_p1/prep_siege.png) · [演練 8 秒](screenshots/finalization_p1/prep_drill.png) · [三種重型敵人血條](screenshots/finalization_p1/enemy_health_bars.png) · [建牆後的戰場](screenshots/finalization_p1/reroute_after_wall.png) · [三敵抵達後的核心讀數](screenshots/finalization_p1/reroute_after_arrival.png)

## 全量回歸

統一入口 **12 套全數通過**。完整對局冒煙以預置滿級炮塔通關 16 波並顯示勝利，無塔對局正常失敗；重開通過。北／南初始佈局、開中線、開後再封三種佈局各通關 16 波。

| 套件 | 結果 |
| --- | --- |
| 核心、邊界、地形、索敵與互動 | 195 通過 |
| 守護者材質、整合與效能 | 材質及效能通過，整合 30 通過 |
| 選單、音訊、觸屏 | 分別 21、92、37 通過 |
| 強化、地形賞金 | 分別 29、16 通過 |
| 第一階段專項 | 統一入口跑過 39 項。隨後補入實際重炮開火和核心路點距離驗證，獨立重跑為 41 通過 |
| 勝敗及重開、三佈局冒煙 | 分別 6、3 通過 |

統一入口日誌位於 `tests/last_run.log`。最終專項及窗口原始日誌為本機備份目錄的 `phase1-headless-verbose.log` 與 `window-final.log`。

## 重跑方式

在收尾工作樹中，先按工程既有流程讓 Godot 4.7.2 完成導入。下例使用 PowerShell，將第一行調整為本機控制台執行檔路徑。

```powershell
$godotExe = 'D:\godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe'
& .\tests\run_tests.ps1 -GodotExe $godotExe
& $godotExe --headless --fixed-fps 60 --path . --script res://tests/finalization_phase1_test.gd
$screenDir = Join-Path (Get-Location) 'docs\screenshots\finalization_p1'
& $godotExe --fixed-fps 60 --resolution 1280x720 --path . --script res://tests/finalization_phase1_test.gd -- "--capture-dir=$screenDir"
```

## 尚待處理

- 既有無頭套件在退出時會報部分資源或 RID 未釋放。專項 `--verbose` 把退出警告定位到既有音訊播放資源。實際窗口專項沒有這類退出錯誤。
- 牆體預覽仍顯示全局路線連通性，場上敵人是否會受困在正式確認時驗證，拒絕原因會顯示在狀態列。
- 高壓 HUD 仍以 10 為分母顯示初始 8 點核心，屬審計另列的核心讀數問題。Windows、Chrome、Edge 發布驗收與強化、波次平衡工作留待後續人工審核。
