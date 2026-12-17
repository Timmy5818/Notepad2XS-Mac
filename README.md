# Notepad2XS for macOS

專家記事本（NotePad2-XS，以 Notepad2 / Notepad2e 為基礎的 Windows 文字編輯器）的 **macOS 原生移植版**，功能對應 Windows 版 R172。
使用 Objective-C++ ＋ AppKit ＋ Scintilla 3.11.2，核心演算法（EXES／AES、CSV、F5 執行選取、中文金額、JPEG 註解等）沿用原版 C++ 程式碼，
與 Windows 版產生的加密檔互通。

- 官方網站與使用手冊：<https://2xs.jplopsoft.idv.tw/>
- 支援 macOS 11 以上，Universal Binary（Intel x86_64 ＋ Apple 晶片 arm64）
- 介面語言（12 種）：繁體中文（預設）、English、日本語、简体中文、한국어、Français、Deutsch、Русский、Español、Português (Brasil)、Italiano、Polski

![主畫面](docs/screenshots/main.png)

## 截圖

### 多分頁

和 TextEdit／Finder 一樣的 macOS 內建分頁。只有一個分頁時也會顯示分頁列與「＋」（可在設定關閉）：

![只有一個分頁](docs/screenshots/single-tab.png)

### 編輯與尋找

| 尋找與取代（醒目提示相同文字） | F5 執行選取（數學運算） |
|---|---|
| ![尋找與取代](docs/screenshots/find-replace.png) | ![F5 數學運算](docs/screenshots/f5-math.png) |

### 加密

| EXES 加密：文字密碼 | EXES 加密：金鑰檔案 |
|---|---|
| ![加密：文字密碼](docs/screenshots/encrypt-password.png) | ![加密：金鑰檔案](docs/screenshots/encrypt-keyfile.png) |

加密後的文件會鎖定為唯讀，標題列顯示加密狀態：

![加密後](docs/screenshots/encrypted.png)

### 設定

| 一般 | 編輯 | 檢視 |
|---|---|---|
| ![設定：一般](docs/screenshots/settings-general.png) | ![設定：編輯](docs/screenshots/settings-editor.png) | ![設定：檢視](docs/screenshots/settings-view.png) |

### 自訂語法配置

「格式 → 自訂語法配置…」：各語言的顏色、字型、粗斜體與關聯副檔名，可匯入／匯出與 Windows 版相同格式的配色檔：

![自訂語法配置](docs/screenshots/syntax-scheme.png)

### 行書籤與區塊折疊

藍、紅兩色書籤（書籤欄左鍵藍色、右鍵紅色），程式碼可依區塊折疊：

![行書籤與區塊折疊](docs/screenshots/bookmarks-folding.png)

### 雲端 X60 檔案

「檔案 → 雲端檔案…」：左側資料夾樹（最多 16 個雲端空間）、後退／前進、詳細資料或圖示檢視、搜尋、上傳、下載、新增加密檔：

![雲端檔案](docs/screenshots/cloud-files.png)

「檔案 → 雲端設定…」：每個空間各自命名、各自測試連線：

![雲端設定](docs/screenshots/cloud-settings.png)

### HTML 排版模式

![HTML 排版模式](docs/screenshots/html-layout.png)

### 人工智慧串流與檔案內容搜尋

| AI 回答邊收邊顯示，可按「停止」 | 搜尋檔案內容（AND／OR） |
|---|---|
| ![AI 串流](docs/screenshots/ai-stream.png) | ![搜尋檔案內容](docs/screenshots/file-search-content.png) |

### 其他工具

| CSV 表格模式 | 人工智慧連接設定 |
|---|---|
| ![CSV 表格模式](docs/screenshots/csv-table.png) | ![人工智慧連接設定](docs/screenshots/ai-settings.png) |

## 下載與安裝

到 [Releases](../../releases) 下載 `Notepad2XS.dmg`，把 App 拖進「應用程式」資料夾。

> 這個版本沒有 Apple 開發者簽章（只有 ad-hoc 簽章）。第一次開啟時請在 Finder 對 App **按右鍵 →「打開」**，
> 或到「系統設定 → 隱私權與安全性」允許開啟。

## 主要功能

| 類別 | 內容 |
|---|---|
| 編輯 | 語法上色、行號、自動換行、分割視窗、尋找／取代（含正規表示式）、行操作、區塊編輯、註解、大小寫與空白整理、排序、區塊折疊、自動補括號／引號、顯示字元資訊 |
| 行書籤 | 藍、紅兩色書籤（書籤欄左鍵藍色、右鍵紅色）；尋找視窗「標記符合的行」；書籤與游標、捲動、縮放存在文件旁的隱藏資料夾 `.2xs`，格式與 Windows 版相同；關閉分頁或結束程式時自動保存書籤 |
| 個別檔案設定 | 每個檔案各自記住語法（格式 → 語法上色）、開檔編碼（以指定編碼重新載入）與自動換行（格式 → 此檔案自動換行）；可個別恢復自動判斷，存在同一個 `.2xs` 設定檔 |
| 雲端 X60 檔案 | 搭配 Windows 版附的 `notepad2xs_cloud_fils_system.php`：最多 16 個雲端空間；雲端檔案視窗（資料夾樹、後退／前進、搜尋、排序、欄位、圖示檢視、上傳與拖曳上傳、下載到本機、新增加密檔、更名、複製、搬移、刪除、屬性）；任何文件都能「另存到雲端」（先以 EXES 加密）；⌘S 以原密碼加密後存回（內容被別人改過時拒絕覆蓋）；書籤、游標、語法等逐檔設定也存在雲端 |
| 進階編輯 | Boost 正規表示式（與 Windows 版同引擎：前後環視、`$1` 取代、`\U` 轉大小寫）；同時編輯相同文字；附加複製、交換剪貼簿；找下一個單字、選取至下一個、對應括號；加上／移除括號與引號；對齊行；起始行號；大綱；狀態列即時計算算式；自動關閉 HTML 標籤 |
| 語法配置 | 自訂各語言的配色、字型與關聯副檔名（可匯入／匯出 Windows 版配色檔）；⇧F12 切換第二組預設配置 |
| 排序與算式 | 框選直欄後依該欄排序、合併；算式答案可切換十進位／十六進位／二進位／八進位（點一下狀態列的答案也可以） |
| 行為設定 | 自動換行的縮排、標記與斷行方式；⌥＋方向鍵加速移動；⌘／⌃＋滾輪整頁捲動或縮放；標題列文字摘要與輸入語言；固定視窗位置；最小化時縮到選單列；執行工具前儲存 |
| 設定檔管理 | Notepad2XS → 設定檔管理：匯出／匯入設定、結束時是否保留這次的變更、記住最近使用的檔案與搜尋字串 |
| 命令列 | `n2xs -g 10,5 檔案`：行號、選取、尋找、編碼、語法、視窗位置等（「說明 → 命令列參數…」有安裝方式與完整清單） |
| 插入 | 圖片轉文字畫（中文字或 ASCII）、系統資訊與診斷報告（網路、路由、磁碟、硬體、錯誤記錄、DNS／TCP 測試等）、HTML 標籤、隨機數字 |
| 檔案與外部工具 | 重新命名、唯讀、同資料夾前後檔案、我的最愛、儲存複本、檔案變更通知、失去焦點時儲存；執行命令、開啟方式、「開始」選單（系統工具、全桌面灰階） |
| 編碼 | UTF-8／UTF-8 BOM／UTF-16 LE・BE／Big5（與 CP950 一致）／GB18030／Shift-JIS／Windows-1252；自動偵測、以指定編碼重新載入 |
| 加解密 | EXES（`.x60`）與 AES-256-GCM（`.u2f`），密碼／金鑰檔案／網址金鑰；開檔自動解密、存檔自動加密；預設密鑰存在鑰匙圈 |
| 壓縮檔 | 直接編輯 ZIP／7Z／TAR（含 gz／bz2／xz）內的文字檔（含 JPG／PNG／WebP 內嵌文字）並回存（驗證後才替換）；其他格式先轉成 ZIP |
| F5 執行選取 | 數學運算式、中文金額、SQL（ODBC／iODBC）、HTTP、FTP、SSH、Shell 指令、`[SYSINFO]`（system_profiler） |
| 人工智慧 | OpenRouter、Google Gemini、NVIDIA、DeepSeek、OpenAI、Claude、Ollama（本機）、Azure OpenAI、Groq、Grok；新服務邊收邊顯示、可停止、收完先預覽；可送出整份文件、選取文字或只送指令；指令範本（API Key 存在鑰匙圈） |
| HTML 排版模式 | 編輯 → 排版模式：在獨立畫布調整字型、字級、顏色、段落、對齊、清單、表格，確定後寫回原始碼；`<head>`、腳本、樣式表與沒改的部分原樣保留 |
| JSON | 工具 → JSON 處理：格式化（兩個空格縮排）／壓縮；獨立的 JSON 語法上色與折疊 |
| 其他工具 | CSV／TSV 表格模式、檔案搜尋（可搜尋內容，支援 AND／OR 與 "片語"）、版本歷史、安全刪除、JPG／PNG／WebP 內嵌文字（明文／AES／EXES）、EXMD3 雜湊、Base64／URL／QP／Hex 編碼 |
| 多分頁 | macOS 內建分頁列；設定可選「在分頁中開啟」或「在新視窗中開啟」、永遠顯示分頁列、重新開啟時還原上次的分頁；重新開啟關閉的分頁（最近 32 個，⇧⌘T）；滑鼠中鍵點分頁關閉；分頁右鍵選單（重新載入、在 Finder 中顯示、在新視窗開啟、關閉其他／全部分頁、全部儲存）；拖曳分頁、合併所有視窗 |
| Dock 選單 | 在 Dock 圖示按右鍵：新增分頁、檔案搜尋、關閉所有分頁、恢復應用預設值 |
| 工具列 | 原版 18 個預設按鈕；右鍵 →「自訂工具列…」可加入其他 25 個按鈕與分隔線；「檢視 → 重設工具列」還原 |

## 分頁快捷鍵

| 動作 | 快捷鍵 |
|---|---|
| 新增分頁 | ⌘T（或分頁列右側「＋」） |
| 關閉分頁 | ⌘W、滑鼠中鍵點分頁 |
| 下一個／上一個分頁 | ⌘⇧] ／ ⌘⇧[、⌃Tab ／ ⌃⇧Tab |
| 切換到第 1～8 個分頁 | ⌘1 ～ ⌘8 |
| 切換到最後一個分頁 | ⌘9 |
| 顯示所有分頁 | ⌘⇧\ |
| 重新開啟關閉的分頁 | ⇧⌘T（或分頁列空白處右鍵） |

「字型…」的快捷鍵改為 ⌃⌘T（⌘T 給新增分頁）。全部儲存為 ⌥⌘S。

## 書籤快捷鍵

| 動作 | 快捷鍵 |
|---|---|
| 循環切換目前行書籤（無 → 藍 → 紅 → 無） | ⌘F2 |
| 下一個／上一個書籤 | ⌥F2 ／ ⌥⇧F2 |
| 設為藍色／紅色 | 在書籤欄按左鍵／右鍵（「檢視 → 顯示書籤欄」） |

文件沒有修改、只改了書籤時按 ⌘S，只會更新 `.2xs`，不會重寫文件。關閉分頁或結束程式時也會自動保存書籤；
關閉時選「不儲存」則保留上次存的書籤（避免文字捨棄後書籤標到別行）。

## 雲端 X60 檔案

1. 把 Windows 版附的 `notepad2xs_cloud_fils_system.php` 與 `notepad2xs_cloud_fils_system.ini` 放在網頁伺服器同一個可寫入的資料夾（INI 的 `allow_from` 設定允許的來源 IP）。
2. 「檔案 → 雲端設定…」輸入顯示名稱與該資料夾網址（例如 `https://example.org/exes/`），按「連線測試」；想先試用可按「官方測試伺服器」。
3. 「檔案 → 另存到雲端…」選空間、資料夾與檔名，設定密碼後上傳；或在雲端檔案視窗按右鍵「新增 EXES 加密檔」。
4. 「檔案 → 雲端檔案…」（⌥⌘O 或 F10）開啟後輸入密碼解密，編輯後按 ⌘S 存回雲端。

雲端檔案視窗的快捷鍵：Return 開啟、F2 更名、Delete 刪除、F5 重新整理、⌥↑ 回上一層、⌥← ／ ⌥→ 後退／前進；可從 Finder 拖曳 `.x60` 檔案到清單上傳。
雲端文件的本機副本只能另存為 `.x60`（內容仍是 EXES 密文）。

## 從原始碼建置

需要 Xcode Command Line Tools（`xcode-select --install`）。

```bash
./build.sh            # Universal Binary（x86_64 + arm64）→ build/Notepad2XS.app
ARCH=x86_64 ./build.sh   # 只編單一架構（較快）
./build.sh dmg        # 另外打包 build/Notepad2XS.dmg
./tests/run_tests.sh  # 單元測試（編碼、文字轉換、加解密向量、F5、壓縮檔、JSON、書籤、圖片內嵌文字、排版模式、檔案搜尋）
UITEST=1 ./build.sh   # 另外建置含自動操作測試工具的版本（build/uitest/，不影響正式版）
```

第一次建置會先把 `vendor/scintilla3112` 編成 `build/libscintilla.a`。

## 專案結構

| 路徑 | 內容 |
|---|---|
| `src/` | App 本體（Objective-C++）：文件、編輯視窗、各功能視窗 |
| `src/core/` | 沿用原版的平台無關 C／C++ 程式碼（加解密、CSV、SQL 結果、檔案搜尋、安全刪除等） |
| `vendor/` | Scintilla 3.11.2（官方 Cocoa 版）、Boost.JSON 所需的精簡子集 |
| `resources/` | Info.plist、圖示、JPG／PNG／WebP 預設底圖、介面翻譯表 `Localization.json` |
| `tests/` | 單元測試與測試向量；`tests/uitest/` 為 GUI 自動操作測試工具 |
| `PLAN.md` | 移植計畫、各階段實作紀錄與驗證結果 |

## 與 Windows 版的差異

- 雲端檔案視窗的欄位設定存在 Mac 版的偏好設定，不是 Windows 版 INI 的 `[Cloud]` 區段
- 沒有移植：WIM 格式、檔案關聯與安裝精靈、文字渲染技術；「系統資訊」與「開始」選單改用 macOS 對應的指令與程式；分頁使用 macOS 內建分頁，所以沒有「固定分頁」與分頁檔案圖示
- 排版模式使用 WebKit（Windows 版使用 IE 的 HTML 元件），按鈕產生的 HTML 寫法可能與 Windows 版略有不同
- 「全桌面灰階」切換的是 macOS「輔助使用 → 顯示器 → 顏色濾鏡」，系統沒有公開介面，未來 macOS 改版可能失效
- DPAPI → 鑰匙圈；WMI → `system_profiler`；WinHTTP → NSURLSession
- 介面與對話框支援 12 種語言；部分少見的錯誤訊息（圖片格式、人工智慧服務回報）仍為繁體中文
- 「縮到選單列」會把整個程式一起收起來（Windows 版是單一視窗縮到通知區域）；「立即儲存設定」等指令在 Mac 上管理的是系統偏好設定，不是 INI 檔

## 授權

BSD 3-Clause（與 Notepad2 相同），詳見 [LICENSE](LICENSE)。第三方元件：Scintilla、Boost、TinyExpr，各自的授權檔案在 `vendor/` 與原始碼中。
