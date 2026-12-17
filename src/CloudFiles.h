// 雲端 X60 檔案（Windows 版 R159～R172）：
// - 「雲端設定」：最多 16 個雲端空間（顯示名稱＋放 notepad2xs_cloud_fils_system.php 的資料夾網址），各自可測試連線
// - 「雲端檔案」：左側資料夾樹（每個空間一個根節點）、後退／前進、搜尋、排序、欄位、圖示檢視、資料夾、
//   上傳、拖曳上傳、下載到本機、新增加密檔、更名、複製、搬移、刪除、屬性
// - 「另存到雲端」：任何文件都能存；明文先以 EXES 加密，已是 X60 密文則直接上傳
// - 逐檔設定（書籤、游標、捲動、縮放、語法、編碼、換行）存在雲端檔案旁的 INI
#pragma once
#import <Cocoa/Cocoa.h>

// 一份雲端檔案（分頁開啟期間的連線與版本資訊）
@interface N2CloudFile : NSObject
@property (nonatomic, copy) NSString *base;          // 資料夾網址（結尾為 /）
@property (nonatomic, copy) NSString *api;           // base + PHP 檔名
@property (nonatomic, copy) NSString *space;         // 雲端空間的顯示名稱
@property (nonatomic, copy) NSString *fileID;        // UUID；空白代表「新增加密檔」尚未第一次儲存
@property (nonatomic, copy) NSString *name;          // 不含 .x60
@property (nonatomic, copy) NSString *folder;        // root 或資料夾 UUID
@property (nonatomic, copy) NSString *title;         // 「名稱.x60 [空間 · 路徑]」
@property (nonatomic, copy) NSString *revision;      // 內容版本（SHA-1）
@property (nonatomic, copy) NSString *prefsRevision; // 逐檔設定版本
@property (nonatomic, copy) NSData *prefsState;      // 上次讀寫的逐檔設定
@property (nonatomic, strong) NSData *payload;       // 開啟時下載的密文（放進分頁後清除）
@property (nonatomic, readonly) BOOL pending;
- (BOOL)isSameFile:(N2CloudFile *)other;
@end

// 「雲端設定」視窗
void N2CloudShowSettings(NSWindow *parent);

// 「雲端檔案」視窗：回傳要開啟的檔案（含 payload；pending 代表新增的加密檔），關閉則回傳 nil。
// updateTab：重新整理、更名或搬移時通知已開啟的分頁更新標題
N2CloudFile *N2CloudBrowse(NSWindow *parent, void (^updateTab)(N2CloudFile *metadata));

// 內容是否為完整的 X60 密文
BOOL N2CloudCanSaveX60(NSData *text);

// 「另存到雲端」
@interface N2CloudSaveRequest : NSObject
@property (nonatomic, copy) NSString *initialName;              // 預填檔名
@property (nonatomic, strong) N2CloudFile *source;              // 目前分頁已是雲端檔案時
@property (nonatomic, copy) BOOL (^isOpen)(N2CloudFile *file);  // 同名檔案已在分頁開啟
@property (nonatomic, copy) BOOL (^unchanged)(void);            // 上傳前確認分頁內容沒有變動
// 產生密文（可能先詢問密碼，顯示在 parent 上）；nil＝取消或失敗（失敗訊息已顯示）
@property (nonatomic, copy) void (^makeCipher)(NSWindow *parent, void (^done)(NSData *cipher));
@end
// 取消或失敗回傳 nil（分頁維持原狀）
N2CloudFile *N2CloudSaveAs(NSWindow *parent, N2CloudSaveRequest *request);

// 「新增加密檔」第一次儲存：建立雲端檔案；同名時詢問新檔名。成功時填入 file 的 ID、名稱與版本
BOOL N2CloudCreate(NSWindow *parent, N2CloudFile *file, NSData *cipher);

// 以 revision 覆蓋雲端內容（⌘S）；成功時更新 file 的名稱、位置與版本
BOOL N2CloudUpload(NSWindow *parent, N2CloudFile *file, NSData *cipher);

// 讀取逐檔設定；失敗回傳 nil（已顯示訊息）
NSData *N2CloudLoadState(NSWindow *parent, N2CloudFile *file);
// 寫入逐檔設定；狀態沒變時不送出。失敗時顯示訊息並回傳 NO
BOOL N2CloudSaveState(NSWindow *parent, N2CloudFile *file, NSData *state);

// 結束程式時呼叫：之後的請求縮短逾時，逐檔設定寫入失敗不跳出訊息
void N2CloudPrepareForTermination(void);

// 雲端訊息（標題為「雲端檔案」）
void N2CloudMessage(NSWindow *parent, NSString *text);
