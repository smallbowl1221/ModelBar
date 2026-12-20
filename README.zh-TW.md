# ModelBar

[English](README.md) · 繁體中文

ModelBar 是 Apple Silicon 專用的 macOS 選單列工具，可查看 GPU 使用率、統一記憶體、記憶體壓力和本機 AI 模型服務。應用程式預設使用繁體中文（台灣），可切換英文，並跟隨系統淺色或深色外觀。

## 介面截圖

<p>
  <a href="docs/screenshots/overview-zh-TW.png"><img src="docs/screenshots/overview-zh-TW.png" width="300" alt="ModelBar 選單列面板，顯示統一記憶體、GPU 使用率、本機服務與系統程序排行"></a>
  <a href="docs/screenshots/settings-zh-TW.png"><img src="docs/screenshots/settings-zh-TW.png" width="400" alt="ModelBar 深色模式的一般設定，包含選單列格式、更新頻率與介面語言"></a>
</p>

## 啟動、編譯與安裝

需使用 Apple Silicon Mac、macOS 14 以上，以及含 Swift 6.0 以上版本的 Apple Command Line Tools。專案可直接從終端機編譯，適用於無第三方套件的環境。

在專案根目錄執行以下指令。

```sh
./build.sh
./build.sh --test
open dist/ModelBar.app
```

`build.sh` 以 Swift Package Manager 建置 Release 版本，將 ARM64 執行檔、Info.plist 和 App Icon 封裝成 `dist/ModelBar.app`，再執行 ad-hoc 簽署及驗證。編譯和測試的中間產物都在 `dist/`。如果在已經受沙盒限制的開發工具內遇到 `sandbox_apply: Operation not permitted`，可在一般終端機執行，或以 `MODELBAR_SWIFTPM_NO_SANDBOX=1 ./build.sh` 略過 SwiftPM 的巢狀沙盒。測試可使用相同環境變數。

安裝或更新前，若 ModelBar 正在從安裝目錄執行，請先透過選單列結束 App。安裝至你的 Applications 目錄即可從 Finder 啟動。

```sh
./install.sh
open ~/Applications/ModelBar.app
```

在設定開啟「登入時自動啟動」可註冊 Apple 的 `SMAppService.mainApp`。若 macOS 要求核准，設定頁會提供前往系統設定的按鈕。啟用嚴重記憶體壓力通知時，macOS 會詢問通知權限。

## 使用

- 選單列預設只顯示 ModelBar 晶片圖示。點開即可查看統一記憶體、GPU、Swap、記憶體壓力、AI 服務與程序記憶體排行。
- 「詳細監控」顯示更多記憶體分類、CPU 取樣與程序資料，包含 PID、父程序、程序足跡、RSS、本機連接埠和可讀取的執行檔路徑。
- 「設定」可切換完整或精簡的選單列文字及其顯示項目，也可調整個別服務、語言、外觀和取樣頻率。系統預設每 3 秒取樣，服務與程序預設每 24 秒掃描。可設定本機服務的 Host、Port 與選用的工作階段 API Key。連線限於 `localhost`、`127.0.0.1` 或 `::1`。
- 「釋放閒置模型」只處理有安全卸載能力且已確認閒置的服務，執行前再讀取最新狀態。操作結果顯示前後兩次系統估算及差值，差值也會受到其他程序的影響。
- 每個 oMLX 伺服器會顯示為一張卡。可點模型旁的「卸載」，也可點「卸載全部模型」釋放伺服器目前載入的模型。oMLX 可能中斷所選模型的推論。若伺服器要求驗證，請在「設定 → 服務 → oMLX」填入 API Key 再按「儲存設定」。儲存成功後會顯示確認訊息，重開 ModelBar 時會自動讀取 Key。
- 允許終止的框架需要手動確認。ModelBar 會檢查目前使用者、PID 和程序啟動時間，並送出一次 SIGTERM。程序逾時仍存在時會顯示原因。確認前請先在該框架確認工作狀態。
- `dist/ModelBar.app/Contents/MacOS/ModelBar --diagnostics` 可執行一次唯讀診斷，列出真實系統取樣以及本機服務摘要。

## 框架支援與降級

| 框架 | 偵測與量測 | 卸載與終止 |
| --- | --- | --- |
| ComfyUI | 預設 8188。使用 `/system_stats` 和 `/queue`。佇列非空即視為忙碌。標準 API 沒有在用模型清單，個別名稱和用量顯示未知。 | 在佇列確認空白後呼叫 `/free`，請服務自行卸載模型與回收推論快取。回應只表示已接收請求，UI 會如實標示。 |
| Ollama | 預設 11434。`/api/ps` 提供已載入的模型及推論引擎回報的配置量。個別模型的即時活動狀態會顯示為未知。 | 個別模型可手動確認後透過空的 generate 請求與 `keep_alive: 0` 要求卸載。Ollama 的排程器會讓已在使用的 runner 完成請求。ModelBar 重新查詢清單，區分已卸載與等待確認。 |
| oMLX | 預設 8000，並使用已辨識程序的 loopback 監聽埠。讀取 `/api/status` 的 `loaded_models`，並以 `/v1/models/status` 補充模型類型。 | 個別和批次卸載都使用 `POST /v1/models/{model_id}/unload`，推論中也可操作。批次卸載會先更新已載入清單，並分別回報各模型的結果。 |
| LM Studio | 預設 1234。`/api/v1/models` 的 `loaded_instances` 提供已載入模型，活動狀態仍未知。 | 文件提供卸載端點，現有偵測無法確認安全的卸載時機。可向同使用者的已辨識 PID 手動確認送出 SIGTERM。 |
| llama.cpp | 預設 8080。對已辨識的伺服器使用 `/models`。直連伺服器若提供 `/slots`，可據以判斷 slot 活動。ModelBar 分別判斷 Router 的模型載入狀態與活躍工作。 | 程序活動顯示為未知或閒置時，可手動確認並向已辨識的程序送出 SIGTERM。 |
| MLX / MLX-LM | 預設 8000，僅在已辨識為 MLX 的程序連接埠上讀取 `/v1/models`。API 只列出可用模型時，逐模型常駐狀態顯示未知。 | 可對已辨識的同使用者程序手動確認送出 SIGTERM。 |
| PyTorch MPS / Python AI | 使用程序名稱、路徑、可讀取的啟動參數與程序樹辨識。Torch 與 MPS 的組合需要明確參數線索。一般 Python 服務若沒有可辨識特徵，只出現在程序清單。 | 可對已辨識的同使用者程序手動確認送出 SIGTERM。 |

## 量測方式

- **統一記憶體**使用 `hw.memsize` 與 Mach VM 統計。已用量估算為可計量的匿名頁面（扣除可清除頁面）、wired 與實體 compressor 頁面之和。可用量為容量減去此估算。快取檔案估算以 file-backed 和 purgeable 頁面為基礎。這些統計欄位與 Activity Monitor 的分類方式可能不同。容量顯示的 GB 採 macOS 硬體規格慣例（1 GB 顯示單位為 1 GiB）。
- **Swap 與壓力**使用 `vm.swapusage`、macOS 記憶體壓力等級與 Dispatch 壓力事件。讀不到時顯示「—」或「無法取得」。
- **GPU**使用 IOKit `PerformanceStatistics` 的可用欄位。欄位名稱及支援情況會隨 GPU 驅動更新。GPU 配置與使用量來自同一池統一記憶體，畫面分別顯示各讀數。GPU 使用率是系統級，沒有可靠的程序或模型 GPU 百分比時顯示未知。
- **程序與模型**是獨立量測。程序足跡來自 `proc_pid_rusage`，詳細資訊也會顯示可取得的 RSS。程序資料會受 macOS 權限限制。個別模型的用量依服務回報。若服務只提供程序用量，個別模型用量顯示未知。
- **資料處理**限本機。HTTP 請求有逾時與回應大小上限，並拒絕重新導向。服務的 API Key 儲存在本機 macOS 鑰匙圈。要移除已儲存的 Key，請在設定清空欄位後按「儲存設定」。

## 專案結構

```text
Sources/ModelBar/       App、SwiftUI Views、ViewModels
Sources/ModelBarCore/   Models、SystemMonitor、GPUMonitor、ProcessMonitor、
                        ModelProviders、MemoryManager、Settings、Utilities
Sources/ModelBarNative/ Mach、sysctl 和 libproc 的薄 C 橋接層
Resources/              Info.plist 與 AppIcon.icns
Scripts/                可重建 App Icon 的 Core Graphics 原始碼
Tests/                  Swift Testing 單元測試
```

新增 API 框架時，在 `ModelProviders` 實作 `ModelProvider` 並註冊於 `ServiceMonitor`。預設卸載行為為不支援。API 尚未驗證時可以加入程序辨識，保留未知狀態。測試的 HTTP 替身只存在於測試目標。

## 測試與效能

在 Apple Silicon 上完成 Release 建置，驗證 App 啟動及 ad-hoc 簽章。使用 `./build.sh --test` 執行單元測試，涵蓋模型偵測、卸載請求與設定。

在搭載 64 GB 統一記憶體的 M5 Pro 上，使用 Release 版、僅圖示模式及預設取樣間隔，於關閉面板時以 macOS `top` 取樣。9 筆樣本的平均 CPU 為 **0.23%**，CPU 峰值為 **0.8%**，`MEM` 峰值約 **35 MiB**。

實機驗證採用唯讀診斷，確認 GPU、記憶體、Swap、記憶體壓力、程序足跡和 ComfyUI 的佇列資料。oMLX 的載入清單與卸載路由亦已依本機 oMLX 0.8.6rc2 所提供的 API 規格核對。

## 解除安裝

先透過選單列結束已安裝的 ModelBar。

```sh
./uninstall.sh
./uninstall.sh --settings  # 如也要移除 UserDefaults，腳本會再詢問
```

解除安裝會移除 `~/Applications/ModelBar.app` 和 ModelBar 的登入項目。加上 `--settings` 會在互動確認後移除 ModelBar 偏好設定。推論服務、模型檔案、工作流程與輸出都由原服務管理。

## API 參考

- [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)
- [ComfyUI 原生路由](https://docs.comfy.org/development/comfyui-server/comms_routes)
- [Ollama Running Models API](https://docs.ollama.com/api/ps)、[keep_alive 說明](https://docs.ollama.com/faq)、[排程器原始碼](https://github.com/ollama/ollama/blob/main/server/sched.go)
- [oMLX 伺服器原始碼](https://github.com/jundot/omlx/blob/main/omlx/server.py)
- [LM Studio 模型清單](https://lmstudio.ai/docs/developer/rest/list)、[卸載 API](https://lmstudio.ai/docs/developer/rest/unload)
- [llama.cpp HTTP Server](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md)
