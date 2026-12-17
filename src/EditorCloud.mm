// 編輯視窗的雲端動作：開啟雲端檔案、存到雲端、⌘S 存回雲端、逐檔設定（對應 Windows 版 Notepad2.c 的雲端分頁流程）
#import "EditorWindowController.h"
#import "Document.h"
#import "CloudFiles.h"
#import "CryptoUI.h"
#import "Localization.h"
#import "ScintillaView.h"
#import "ArchiveEdit.h"
#include "CloudCore.h"
#include "ExAlgorithms.h"
#include <string>

static NSArray<Document *> *AllDocuments(void) {
    NSMutableArray *docs = [NSMutableArray array];
    for (NSDocument *d in NSDocumentController.sharedDocumentController.documents)
        if ([d isKindOfClass:Document.class]) [docs addObject:d];
    return docs;
}

static Document *DocumentForCloud(N2CloudFile *file) {
    for (Document *d in AllDocuments()) if ([d.cloud isSameFile:file]) return d;
    return nil;
}

// 雲端清單重新整理、更名或搬移後：更新已開啟分頁的標題
static void RefreshCloudTitle(N2CloudFile *metadata) {
    Document *d = DocumentForCloud(metadata);
    if (!d || ([d.cloud.title isEqualToString:metadata.title] && [d.cloud.folder isEqualToString:metadata.folder])) return;
    d.cloud.name = metadata.name;
    d.cloud.folder = metadata.folder;
    d.cloud.title = metadata.title;
    for (NSWindowController *wc in d.windowControllers) [wc synchronizeWindowTitleWithDocumentName];
}

void N2OpenCloudFiles(EditorWindowController *anchor) {
    N2CloudFile *file = N2CloudBrowse(anchor.window, ^(N2CloudFile *meta) { RefreshCloudTitle(meta); });
    if (!file) return;
    Document *existing = DocumentForCloud(file);
    if (existing) {
        [existing.editor.window makeKeyAndOrderFront:nil];
        return;
    }
    NSError *err = nil;
    NSDocumentController *dc = NSDocumentController.sharedDocumentController;
    Document *doc = (Document *)[dc openUntitledDocumentAndDisplay:NO error:&err];
    if (![doc isKindOfClass:Document.class]) { if (err) [NSApp presentError:err]; return; }
    doc.cloud = file;
    [doc makeWindowControllers];
    EditorWindowController *ed = doc.editor;
    if (file.pending) {
        // 新增加密檔：空白分頁，維持「未儲存」直到第一次存檔
        doc.encoding = N2EncodingUTF8;
        [ed markDirtyWithoutUndo];
    } else {
        [doc loadCloudCiphertext:file.payload];   // 密文：唯讀，視窗出現後詢問密碼
        file.payload = nil;
        // 逐檔設定在解密後才套用（書籤、游標、語法、編碼、換行）
        NSData *state = N2CloudLoadState(anchor.window, file);
        if (state && ![ed.bookmarks stageCloudState:state]) N2CloudMessage(anchor.window, N2L(@"無法讀取這份雲端檔案的逐檔設定。"));
    }
    NSWindow *w = ed.window;
    if (anchor.window) {
        w.tabbingMode = NSWindowTabbingModeAutomatic;
        [anchor.window addTabbedWindow:w ordered:NSWindowAbove];
    }
    [ed synchronizeWindowTitleWithDocumentName];
    [doc showWindows];
    [w makeKeyAndOrderFront:nil];
    // 啟動時自動建立、沒有內容的空白分頁：關掉它
    Document *anchorDoc = anchor.doc;
    if (anchorDoc && anchorDoc != doc && !anchorDoc.fileURL && !anchorDoc.cloud && !anchorDoc.isDocumentEdited &&
        anchor.textAsUTF8.length == 0)
        [anchorDoc close];
}

@implementation EditorWindowController (Cloud)

- (IBAction)showCloudFiles:(id)sender { N2OpenCloudFiles(self); }
- (IBAction)showCloudSettings:(id)sender { N2CloudShowSettings(self.window); }

// 解密後仍記住 EXES 密碼：存到雲端時直接沿用
- (BOOL)hasExesCredential {
    Document *doc = self.doc;
    return (doc.cryptoState == N2CryptoDecryptedAuto || doc.cryptoState == N2CryptoDecryptedManual) &&
           doc.cryptoAlgorithm == N2CryptoEXES && doc.credential != nil;
}

- (BOOL)canSaveToCloud {
    Document *doc = self.doc;
    if (!doc) return NO;
    if (!doc.isCryptoLocked) return !doc.cloud || doc.cloud.pending || self.hasExesCredential;
    // 鎖定中：必須是 X60 密文。選單檢查只看長度與開頭（完整檢查在執行時）
    sptr_t len = [self.primarySci message:SCI_GETLENGTH];
    if (len < 203 || (len - 203) % 5) return NO;
    const char *p = (const char *)[self.primarySci message:SCI_GETCHARACTERPOINTER];
    return p && p[0] == 'X' && p[1] == '6' && p[2] == '0';
}

// 把目前文字加密成 X60。有記住的 EXES 密碼就沿用，否則詢問新密碼（newCredential 回傳新密碼）。
// 取消或失敗時 cipher 為 nil（失敗訊息已顯示）
- (void)makeCloudCipher:(NSWindow *)parent completion:(void (^)(NSData *cipher, N2Credential *newCredential))completion {
    NSData *text = self.textAsUTF8;
    if (text.length > 64ull * 1024 * 1024) { N2CloudMessage(parent, N2L(@"檔案超過可處理的大小。")); completion(nil, nil); return; }
    NSUInteger count = self.modificationCount;
    BOOL remembered = self.hasExesCredential;
    void (^encrypt)(N2Credential *) = ^(N2Credential *cred) {
        std::string plain((const char *)text.bytes, text.length);
        N2RunCryptoJob(parent, [NSString stringWithFormat:@"%@ %@", @"EXES", N2L(@"加密中")], ^std::string {
            std::string pw = cred.secret;
            std::string out = xs::exesEncrypt(plain, pw);
            std::fill(pw.begin(), pw.end(), '\0');
            return out;
        }, ^(BOOL ok, const std::string &cipher, NSString *err) {
            if (!ok || self.modificationCount != count) {
                N2CloudMessage(parent, N2L(@"雲端儲存未完成，請確認後重試。"));
                completion(nil, nil);
                return;
            }
            completion([NSData dataWithBytes:cipher.data() length:cipher.size()], remembered ? nil : cred);
        });
    };
    if (remembered) { encrypt(self.doc.credential); return; }
    [N2PasswordDialog runForWindow:parent algorithm:N2CryptoEXES encrypt:YES completion:^(N2Credential *cred) {
        if (cred) encrypt(cred); else completion(nil, nil);
    }];
}

// 之後 ⌘S 沿用這組密碼
- (void)rememberCloudCredential:(N2Credential *)cred {
    if (!cred) return;
    Document *doc = self.doc;
    doc.cryptoState = N2CryptoDecryptedAuto;
    doc.cryptoAlgorithm = N2CryptoEXES;
    doc.credential = cred;
}

- (NSString *)cloudInitialName {
    Document *doc = self.doc;
    if (doc.cloud) return doc.cloud.name;
    NSString *path = doc.archiveLink ? doc.archiveLink.memberPath : doc.fileURL.path;
    std::u16string u((size_t)path.length, u'\0');
    [path getCharacters:(unichar *)u.data() range:NSMakeRange(0, path.length)];
    std::u16string_view name = xs::cloud::localSaveName(u);
    return [NSString stringWithCharacters:(const unichar *)name.data() length:name.size()];
}

// 「另存到雲端」：明文先以 EXES 加密再上傳，已是 X60 密文則直接上傳；成功後分頁改為雲端檔案，本機檔案保留
- (IBAction)saveToCloud:(id)sender {
    Document *doc = self.doc;
    if (![self canSaveToCloud]) { NSBeep(); return; }
    N2CloudFile *previous = doc.cloud;
    NSData *text = self.textAsUTF8;
    // 圖片的明文內嵌文字即使看起來像 X60，也當成一般文字加密
    BOOL raw = !self.hasExesCredential && !(doc.isImageDocument && !doc.isCryptoLocked) && N2CloudCanSaveX60(text);
    if (doc.isCryptoLocked && !raw) { N2CloudMessage(self.window, N2L(@"檔案內容不符合 X60 格式。")); return; }
    NSUInteger count = self.modificationCount;
    __block N2Credential *newCredential = nil;
    N2CloudSaveRequest *request = [N2CloudSaveRequest new];
    request.initialName = self.cloudInitialName;
    request.source = previous;
    request.isOpen = ^BOOL(N2CloudFile *f) { return DocumentForCloud(f) != nil; };
    request.unchanged = ^BOOL { return self.modificationCount == count && doc.cloud == previous; };
    request.makeCipher = ^(NSWindow *parent, void (^done)(NSData *)) {
        if (raw) { done(text); return; }
        [self makeCloudCipher:parent completion:^(NSData *cipher, N2Credential *cred) {
            newCredential = cred;
            done(cipher);
        }];
    };
    N2CloudFile *file = N2CloudSaveAs(self.window, request);
    if (!file) return;

    NSString *language = doc.effectiveLanguageID;
    [doc becomeCloudFile:file];
    if (!doc.languageID && ![language isEqualToString:@"text"]) doc.languageID = language;   // 沒有副檔名可判斷：沿用目前的語法
    [self rememberCloudCredential:newCredential];
    BOOL cipherOnly = raw && (!previous || previous.pending);
    if (cipherOnly) {
        // 分頁保留密文（鎖定），解密後即可繼續編輯與儲存
        doc.cryptoState = N2CryptoLockedExternal;
        doc.cryptoAlgorithm = N2CryptoEXES;
        doc.credential = nil;
        doc.pendingAutoDecrypt = NO;
    }
    doc.encoding = N2EncodingUTF8;
    [self markSavedAtModification:count];
    [doc updateChangeCount:NSChangeCleared];
    [self updateCryptoAppearance];
    [self synchronizeWindowTitleWithDocumentName];
    [self updateStatus];

    NSData *initial = doc.cloudInitialState;
    doc.cloudInitialState = nil;
    NSData *state = N2CloudLoadState(self.window, file);
    if (!state) return;
    if (!cipherOnly) {
        if (!doc.isCryptoLocked) [self saveCloudViewIncludingBookmarks:YES];
        else if (previous.prefsState.length && ![previous.prefsState isEqualToData:state]) N2CloudSaveState(self.window, file, previous.prefsState);
    } else if (state.length) {
        [self.bookmarks stageCloudState:state];
    } else if (initial.length) {
        // 雲端沒有逐檔設定：寫入加密前的書籤與檢視，解密後還原
        [self.bookmarks stageCloudState:initial];
        N2CloudSaveState(self.window, file, initial);
    }
}

// EXES 加密前記住書籤與檢視（之後存到雲端時當作初始逐檔設定）
- (void)rememberStateBeforeEncryption {
    Document *doc = self.doc;
    if (doc.cloud) return;
    doc.cloudInitialState = [self.bookmarks cloudSnapshot:self.sci includeBookmarks:YES];
}

// ⌘S：以解密時的密碼 EXES 加密後覆蓋雲端（版本不符時拒絕，避免蓋掉別人的修改）。
// 新增的加密檔第一次儲存時先詢問密碼，再建立雲端檔案
- (void)saveCloudDocument:(void (^)(BOOL))completion {
    Document *doc = self.doc;
    N2CloudFile *file = doc.cloud;
    void (^finish)(BOOL) = ^(BOOL ok) { if (completion) completion(ok); };
    if (!file) { finish(NO); return; }
    const BOOL creating = file.pending;
    if (doc.isCryptoLocked || (!creating && !self.hasExesCredential)) {
        N2CloudMessage(self.window, N2L(@"請先解密這份 X60 文件，再儲存至雲端。"));
        finish(NO);
        return;
    }
    if (!doc.isDocumentEdited && !creating) {
        [self saveCloudViewIncludingBookmarks:YES];
        finish(YES);
        return;
    }
    NSUInteger count = self.modificationCount;
    [self makeCloudCipher:self.window completion:^(NSData *cipher, N2Credential *cred) {
        if (!cipher) { finish(NO); return; }
        if (doc.cloud != file) { N2CloudMessage(self.window, N2L(@"雲端儲存未完成，請確認後重試。")); finish(NO); return; }
        if (!(creating ? N2CloudCreate(self.window, file, cipher) : N2CloudUpload(self.window, file, cipher))) { finish(NO); return; }
        [self rememberCloudCredential:cred];
        if (self.modificationCount != count) {
            N2CloudMessage(self.window, N2L(@"雲端儲存未完成，請確認後重試。"));
            finish(NO);
            return;
        }
        [self markSavedAtModification:count];
        [doc updateChangeCount:NSChangeCleared];
        if (cred) [self updateCryptoAppearance];
        [self synchronizeWindowTitleWithDocumentName];
        if (creating) N2CloudLoadState(self.window, file);   // 取得逐檔設定的版本後才能寫入
        [self saveCloudViewIncludingBookmarks:YES];
        [self updateStatus];
        finish(YES);
    }];
}

- (BOOL)validateCloudItem:(NSMenuItem *)item handled:(BOOL *)handled {
    *handled = YES;
    if (item.action == @selector(saveToCloud:)) return [self canSaveToCloud];
    if (item.action == @selector(revertDocumentToSaved:) && self.doc.cloud) return NO;
    *handled = NO;
    return YES;
}

// 逐檔設定：⌘S 與關閉分頁時保存；捨棄修改時（includeBookmarks=NO）保留原先儲存的書籤
- (void)saveCloudViewIncludingBookmarks:(BOOL)includeBookmarks {
    Document *doc = self.doc;
    N2CloudFile *file = doc.cloud;
    // 還沒解密（設定尚未套用）時，畫面是密文：不能拿來覆蓋雲端的書籤與檢視
    if (!file || doc.isCryptoLocked || self.bookmarks.hasPendingCloudState || !file.prefsRevision.length) return;
    NSData *state = [self.bookmarks cloudSnapshot:self.sci includeBookmarks:includeBookmarks];
    if (!state || [state isEqualToData:file.prefsState ?: [NSData data]]) return;
    if (N2CloudSaveState(self.window, file, state)) [self.bookmarks commitCloudSnapshot:state];
}

@end
