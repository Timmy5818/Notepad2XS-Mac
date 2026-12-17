// 雲端 X60 檔案（對應 Windows 版 R172 CloudFiles.cpp，API v2；伺服器為 notepad2xs_cloud_fils_system.php）
#import "CloudFiles.h"
#import "Localization.h"
#import "SyntaxStyles.h"
#include "CloudCore.h"
#include "ExAlgorithms.h"
#include <functional>
#include <map>
#include <sys/stdio.h>
#include <string>
#include <vector>

using namespace xs::cloud;

static NSString *const kCloudBaseKey = @"CloudApiPath";               // 1.3.0 以前只有一個空間（自動轉入 CloudProfiles）
static NSString *const kCloudProfilesKey = @"CloudProfiles";          // [{slot, name, apiPath, lastSaveFolder}]
static NSString *const kCloudActiveKey = @"CloudActiveProfile";       // 選取中的空間編號
static NSString *const kCloudTreeWidthKey = @"CloudBrowserTreeWidth";
static NSString *const kCloudTreeVisibleKey = @"CloudBrowserTreeVisible";
static NSString *const kCloudViewKey = @"CloudFileView";              // Details／Icons
static NSString *const kCloudColumnsVisibleKey = @"CloudFileColumnsVisible";
static NSString *const kCloudColumnsOrderKey = @"CloudFileColumnsOrder";
static NSString *const kCloudColumnsWidthsKey = @"CloudFileColumnsWidths";
static NSString *const kCloudSortKey = @"CloudFileSort";
static NSString *const kCloudSortAscendingKey = @"CloudFileSortAscending";

#pragma mark - 錯誤

namespace {
struct Issue {
    NSString *text;
    NSInteger status = 0;
};
[[noreturn]] void Fail(NSString *zh, NSInteger status = 0) { throw Issue{N2L(zh), status}; }

NSString *IssueText(const Issue &issue) {
    if (!issue.status) return issue.text;
    return [NSString stringWithFormat:@"%@ (HTTP %ld)", issue.text, (long)issue.status];
}

std::u16string U16(NSString *s) {
    std::u16string r(s.length, u'\0');
    [s getCharacters:(unichar *)r.data() range:NSMakeRange(0, s.length)];
    return r;
}
bool ValidName(NSString *name) { return name && validName(U16(name)); }
bool ValidId(NSString *s) { return s && validId(s.UTF8String ?: ""); }
bool ValidFolder(NSString *s) { return s && validFolder(s.UTF8String ?: ""); }
bool ValidRevision(NSString *s) { return s && validRevision(s.UTF8String ?: ""); }
NSString *Encode(NSString *s) {
    std::string e = encode(s.UTF8String ?: "");
    return [NSString stringWithUTF8String:e.c_str()];
}
}

void N2CloudMessage(NSWindow *parent, NSString *text) {
    NSAlert *a = [NSAlert new];
    a.alertStyle = NSAlertStyleWarning;
    a.messageText = N2L(@"雲端檔案");
    a.informativeText = text ?: @"";
    [a addButtonWithTitle:N2L(@"確定")];
    [a runModal];
}

static void ShowIssue(const Issue &issue) { N2CloudMessage(nil, IssueText(issue)); }

#pragma mark - N2CloudFile

static bool SameBase(NSString *a, NSString *b) { return sameEndpoint(endpoint(a.UTF8String ?: ""), endpoint(b.UTF8String ?: "")); }

@implementation N2CloudFile
- (BOOL)pending { return !self.fileID.length; }
- (BOOL)isSameFile:(N2CloudFile *)other {
    return other && !self.pending && [self.fileID isEqualToString:other.fileID] && SameBase(self.base, other.base);
}
@end

@implementation N2CloudSaveRequest
@end

#pragma mark - HTTP

namespace {
struct Reply {
    NSInteger status = 0;
    NSData *body;
    NSString *revision;   // X-Notepad2XS-Revision（download）
};

struct Location {
    NSString *base, *api;
    NSString *space = nil;   // 顯示名稱
};

Location LocationFor(NSString *base) {
    if (!base.length || ![base stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
        Fail(@"請先在「雲端設定」填寫 API 路徑。");
    Endpoint e = endpoint(base.UTF8String ?: "");
    if (!e.ok) Fail(@"請輸入 HTTP 或 HTTPS 的資料夾網址。");
    return {[NSString stringWithUTF8String:e.base.c_str()], [NSString stringWithUTF8String:e.api.c_str()]};
}

bool gTerminating = false;   // 結束程式中：縮短逾時、不跳出訊息
}

// 不跟隨轉址（與 Windows 版相同）：3xx 直接當成回應，避免 POST 變成 GET 或把密文送到其他主機
@interface N2CloudNoRedirect : NSObject <NSURLSessionTaskDelegate>
@end
@implementation N2CloudNoRedirect
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
@end

void N2CloudPrepareForTermination(void) { gTerminating = true; }

namespace {
NSURLSession *Session(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        c.URLCache = nil;
        c.HTTPCookieStorage = nil;
        c.timeoutIntervalForRequest = 60;
        c.timeoutIntervalForResource = 600;
        session = [NSURLSession sessionWithConfiguration:c delegate:[N2CloudNoRedirect new] delegateQueue:nil];
    });
    return session;
}

// 同步送出（與 Windows 版相同：操作期間等候伺服器回應）；不跟隨轉址
Reply Request(const Location &loc, NSString *query, BOOL post = NO, NSData *body = nil,
              NSString *contentType = nil, NSUInteger limit = 5 * 1024 * 1024) {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@?func=%@", loc.api, query]];
    if (!url) Fail(@"請輸入 HTTP 或 HTTPS 的資料夾網址。");
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url];
    r.HTTPMethod = post ? @"POST" : @"GET";
    if (gTerminating) r.timeoutInterval = 8;
    [r setValue:@"application/json, text/plain" forHTTPHeaderField:@"Accept"];
    if (post) {
        [r setValue:contentType ?: @"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
        r.HTTPBody = body ?: [NSData data];
    }
    __block Reply reply;
    __block BOOL failed = NO;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    // 連線測試與讀取清單在背景執行：只有主執行緒才換游標
    const BOOL onMain = NSThread.isMainThread;
    NSCursor *previous = onMain ? NSCursor.currentCursor : nil;
    if (onMain) [NSCursor.operationNotAllowedCursor set];
    NSURLSessionDataTask *task = [Session() dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSHTTPURLResponse *http = [resp isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)resp : nil;
        if (err || !http) failed = YES;
        else {
            reply.status = http.statusCode;
            reply.body = data ?: [NSData data];
            reply.revision = [http valueForHTTPHeaderField:@"X-Notepad2XS-Revision"];
        }
        dispatch_semaphore_signal(done);
    }];
    [task resume];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (onMain) [previous set];
    if (failed) Fail(@"連線失敗或逾時，請檢查 API 路徑與連線。");
    if (reply.body.length > limit) Fail(@"檔案超過可處理的大小。");
    return reply;
}

NSDictionary *Parse(const Reply &reply) {
    id value = reply.body.length ? [NSJSONSerialization JSONObjectWithData:reply.body options:0 error:nil] : nil;
    if (![value isKindOfClass:NSDictionary.class]) Fail(@"伺服器回應有誤或未完成操作。");
    return value;
}

void Verify(const Reply &reply) {
    if (reply.status == 200 || reply.status == 201) return;
    NSString *zh = @"伺服器回應有誤或未完成操作。";
    switch (reply.status) {
        case 401: case 403: zh = @"伺服器拒絕存取。請檢查來源 IP 白名單。"; break;
        case 404: zh = @"找不到指定的雲端檔案或 API。"; break;
        case 409: zh = @"雲端已有同名檔案。"; break;
        case 413: zh = @"檔案超過可處理的大小。"; break;
        case 422: zh = @"檔案內容不符合 X60 格式。"; break;
        default: break;
    }
    if (reply.status == 404 || reply.status == 409) {
        id value = reply.body.length ? [NSJSONSerialization JSONObjectWithData:reply.body options:0 error:nil] : nil;
        NSString *code = [value isKindOfClass:NSDictionary.class] ? value[@"error"] : nil;
        if ([code isKindOfClass:NSString.class]) {
            NSDictionary *reasons = @{
                @"revision_conflict": @"雲端檔案在開啟後已變更。請重新開啟並比對內容。",
                @"folder_not_found": @"找不到資料夾。請重新整理清單。",
                @"folder_not_empty": @"請先移出這個資料夾中的檔案與子資料夾。",
                @"folder_exists": @"這個位置已有同名資料夾。",
                @"folder_limit": @"已達到資料夾數量或層級上限。",
                @"folder_cycle": @"請選擇這個資料夾及其子資料夾以外的位置。",
                @"preferences_conflict": @"雲端檔案或逐檔設定已更新，這次逐檔設定未寫入。",
            };
            if (reasons[code]) zh = reasons[code];
        }
    }
    Fail(zh, reply.status);
}

NSDictionary *JsonResult(const Reply &reply) {
    Verify(reply);
    NSDictionary *o = Parse(reply);
    NSNumber *ok = o[@"ok"];
    if (![ok isKindOfClass:NSNumber.class] || !ok.boolValue) Fail(@"伺服器回應有誤或未完成操作。");
    return o;
}

NSString *String(NSDictionary *o, NSString *key) {
    id v = o[key];
    if (![v isKindOfClass:NSString.class]) Fail(@"伺服器回應有誤或未完成操作。");
    return v;
}

uint64_t Number(NSDictionary *o, NSString *key) {
    id v = o[key];
    if (![v isKindOfClass:NSNumber.class] || [v doubleValue] < 0) Fail(@"伺服器回應有誤或未完成操作。");
    return [v unsignedLongLongValue];
}

NSString *NamedQuery(NSString *folder, NSString *name) {
    return [NSString stringWithFormat:@"folder=%@&name=%@", folder, Encode(name)];
}

NSData *Form(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

NSDictionary *Upload(const Location &loc, NSString *target, NSString *revision, NSData *bytes) {
    if (bytes.length > cipherLimit) Fail(@"檔案超過可處理的大小。");
    NSString *q = [@"update&" stringByAppendingString:target];
    if (revision.length) q = [q stringByAppendingFormat:@"&overwrite=1&revision=%@", revision];
    return JsonResult(Request(loc, q, YES, bytes, @"text/plain; charset=US-ASCII", 5 * 1024 * 1024));
}

NSString *CloudTitle(const Location &loc, NSString *name, NSString *path) {
    return [NSString stringWithFormat:@"%@.x60 [%@%@]", name, loc.space.length ? loc.space : N2L(@"雲端"), path.length ? [@" · " stringByAppendingString:path] : @""];
}

N2CloudFile *MetadataFile(const Location &loc, NSDictionary *result) {
    NSDictionary *o = result[@"file"];
    if (![o isKindOfClass:NSDictionary.class]) Fail(@"伺服器回應有誤或未完成操作。");
    N2CloudFile *f = [N2CloudFile new];
    f.base = loc.base;
    f.api = loc.api;
    f.space = loc.space;
    f.fileID = String(o, @"id");
    f.name = String(o, @"name");
    f.folder = String(o, @"folder");
    f.revision = String(o, @"revision");
    if (!ValidId(f.fileID) || !ValidName(f.name) || !ValidFolder(f.folder) || !ValidRevision(f.revision))
        Fail(@"伺服器回應有誤或未完成操作。");
    f.title = CloudTitle(loc, f.name, String(o, @"folder_path"));
    return f;
}

Location LocationOf(N2CloudFile *f) { return {f.base, f.api, f.space}; }

// 在主執行緒執行（強制回應視窗、選單追蹤期間也會執行；dispatch_async 在巢狀情況下會等到外層結束）
void OnMain(void (^block)(void)) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, block);
    CFRunLoopWakeUp(CFRunLoopGetMain());
}
void InBackground(void (^work)(void), void (^done)(void)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ work(); OnMain(done); });
}

// 結束強制回應視窗；不是由事件觸發時（例如加密完成），補送一個空事件讓 runModal 立刻返回
void EndModal(NSModalResponse code) {
    [NSApp stopModalWithCode:code];
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0
                                     windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
}

NSString *Trim(NSString *s) { return [s ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
NSString *FromU16(std::u16string_view v) { return [NSString stringWithCharacters:(const unichar *)v.data() length:v.size()]; }
NSString *WithoutX60(NSString *name) { std::u16string u = U16(name ?: @""); return FromU16(withoutX60(u)); }
}

#pragma mark - 雲端空間（R172：最多 16 個）

@interface N2CloudProfile : NSObject
@property (nonatomic) NSInteger slot;   // 1～16；0 代表暫時加入的「原始空間」（不保存）
@property (nonatomic, copy) NSString *name, *apiPath, *lastSaveFolder;
- (NSString *)displayName;
@end
@implementation N2CloudProfile
- (NSString *)displayName {
    return self.name.length ? self.name : [NSString stringWithFormat:@"%@ %02ld", N2L(@"雲端空間"), (long)self.slot];
}
@end

static NSMutableArray<N2CloudProfile *> *ReadProfiles(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableArray<N2CloudProfile *> *profiles = [NSMutableArray array];
    NSArray *stored = [d arrayForKey:kCloudProfilesKey];
    if (!stored) {
        // 1.3.0 以前的單一網址：當成第 1 個空間
        NSString *old = [d stringForKey:kCloudBaseKey];
        if (!old.length) return profiles;
        N2CloudProfile *p = [N2CloudProfile new];
        p.slot = 1; p.apiPath = old; p.name = p.displayName;
        [profiles addObject:p];
        return profiles;
    }
    NSMutableIndexSet *seen = [NSMutableIndexSet indexSet];
    for (NSDictionary *o in stored) {
        if (![o isKindOfClass:NSDictionary.class] || ![o[@"slot"] isKindOfClass:NSNumber.class] ||
            ![o[@"apiPath"] isKindOfClass:NSString.class]) continue;
        N2CloudProfile *p = [N2CloudProfile new];
        p.slot = [o[@"slot"] integerValue];
        p.apiPath = o[@"apiPath"];
        p.name = [o[@"name"] isKindOfClass:NSString.class] ? o[@"name"] : @"";
        p.lastSaveFolder = [o[@"lastSaveFolder"] isKindOfClass:NSString.class] ? o[@"lastSaveFolder"] : nil;
        if (p.slot < 1 || p.slot > maxProfiles || [seen containsIndex:(NSUInteger)p.slot] || !p.apiPath.length) continue;
        [seen addIndex:(NSUInteger)p.slot];
        [profiles addObject:p];
    }
    [profiles sortUsingComparator:^NSComparisonResult(N2CloudProfile *a, N2CloudProfile *b) { return [@(a.slot) compare:@(b.slot)]; }];
    return profiles;
}

static void WriteProfiles(NSArray<N2CloudProfile *> *profiles) {
    NSMutableArray *out = [NSMutableArray array];
    for (N2CloudProfile *p in profiles) {
        if (!p.slot || !p.apiPath.length) continue;
        NSMutableDictionary *o = [@{@"slot": @(p.slot), @"name": p.name ?: @"", @"apiPath": p.apiPath} mutableCopy];
        if (p.lastSaveFolder.length) o[@"lastSaveFolder"] = p.lastSaveFolder;
        [out addObject:o];
    }
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setObject:out forKey:kCloudProfilesKey];
    [d removeObjectForKey:kCloudBaseKey];
}

// 選取中的空間；紀錄的空間已移除時用第一個
static NSUInteger ActiveProfileIndex(NSArray<N2CloudProfile *> *profiles) {
    NSInteger slot = [NSUserDefaults.standardUserDefaults integerForKey:kCloudActiveKey];
    for (NSUInteger i = 0; i < profiles.count; ++i) if (profiles[i].slot == slot) return i;
    return 0;
}

// 另存成功後記住目的資料夾（網址在這期間被改過時不寫入）
static void RememberSaveFolder(N2CloudProfile *profile, NSString *folder) {
    if (!profile.slot) return;
    NSMutableArray<N2CloudProfile *> *all = ReadProfiles();
    for (N2CloudProfile *p in all)
        if (p.slot == profile.slot && [p.apiPath isEqualToString:profile.apiPath]) { p.lastSaveFolder = folder; WriteProfiles(all); return; }
}


BOOL N2CloudCanSaveX60(NSData *text) {
    return text.length && xs::validX60Envelope(std::string_view((const char *)text.bytes, text.length));
}

#pragma mark - 簡易表單視窗（設定、檔名、目的地、資料夾、衝突處理）

@interface N2CloudForm : NSObject <NSWindowDelegate>
@property (nonatomic, strong) NSPanel *panel;
@property (nonatomic, strong) NSStackView *rows;
@property (nonatomic, strong) NSStackView *buttons;
@property (nonatomic) NSInteger result;
@property (nonatomic, copy) BOOL (^validate)(NSInteger code);   // 回傳 NO：不關閉
@end

@implementation N2CloudForm {
    NSMutableDictionary<NSNumber *, NSButton *> *_byCode;
}

+ (instancetype)formWithTitle:(NSString *)title {
    N2CloudForm *f = [N2CloudForm new];
    f->_byCode = [NSMutableDictionary dictionary];
    f.panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 440, 120)
                                         styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                           backing:NSBackingStoreBuffered defer:NO];
    f.panel.title = title;
    f.panel.delegate = f;
    f.panel.releasedWhenClosed = NO;
    f.rows = [NSStackView stackViewWithViews:@[]];
    f.rows.orientation = NSUserInterfaceLayoutOrientationVertical;
    f.rows.alignment = NSLayoutAttributeLeading;
    f.rows.spacing = 10;
    f.buttons = [NSStackView stackViewWithViews:@[]];
    f.buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    f.buttons.spacing = 8;
    NSStackView *all = [NSStackView stackViewWithViews:@[f.rows, f.buttons]];
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    all.alignment = NSLayoutAttributeTrailing;
    all.spacing = 18;
    all.edgeInsets = NSEdgeInsetsMake(18, 20, 16, 20);
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [f.panel.contentView addSubview:all];
    [NSLayoutConstraint activateConstraints:@[
        [all.leadingAnchor constraintEqualToAnchor:f.panel.contentView.leadingAnchor],
        [all.trailingAnchor constraintEqualToAnchor:f.panel.contentView.trailingAnchor],
        [all.topAnchor constraintEqualToAnchor:f.panel.contentView.topAnchor],
        [all.bottomAnchor constraintEqualToAnchor:f.panel.contentView.bottomAnchor],
        [f.rows.leadingAnchor constraintEqualToAnchor:all.leadingAnchor constant:20],
        [f.buttons.trailingAnchor constraintEqualToAnchor:all.trailingAnchor constant:-20],
        [f.rows.widthAnchor constraintGreaterThanOrEqualToConstant:380],
    ]];
    return f;
}

- (void)addRow:(NSView *)view { [self.rows addArrangedSubview:view]; }

- (void)addText:(NSString *)text {
    NSTextField *t = [NSTextField wrappingLabelWithString:text];
    t.selectable = YES;
    t.preferredMaxLayoutWidth = 400;
    [self addRow:t];
}

// 「標籤：欄位（＋後綴）」一列
- (void)addLabel:(NSString *)label field:(NSView *)field suffix:(NSString *)suffix {
    NSTextField *l = [NSTextField labelWithString:label];
    [l setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSMutableArray *views = [NSMutableArray arrayWithObjects:l, field, nil];
    if (suffix) [views addObject:[NSTextField labelWithString:suffix]];
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.spacing = 8;
    [field.widthAnchor constraintGreaterThanOrEqualToConstant:300].active = YES;
    [self addRow:row];
}

- (NSButton *)addButton:(NSString *)title code:(NSInteger)code key:(NSString *)key {
    NSButton *b = [NSButton buttonWithTitle:title target:self action:@selector(pressed:)];
    b.tag = code;
    if (key) b.keyEquivalent = key;
    [self.buttons insertArrangedSubview:b atIndex:0];   // 先加入的按鈕在最右邊（與 NSAlert 相同）
    _byCode[@(code)] = b;
    return b;
}

- (void)pressed:(NSButton *)b {
    if (self.validate && !self.validate(b.tag)) return;
    self.result = b.tag;
    [NSApp stopModalWithCode:b.tag];
}

- (BOOL)windowShouldClose:(NSWindow *)w {
    self.result = NSModalResponseCancel;
    [NSApp stopModalWithCode:NSModalResponseCancel];
    return NO;
}

- (NSInteger)run {
    [self.panel layoutIfNeeded];
    NSSize fit = self.panel.contentView.fittingSize;
    [self.panel setContentSize:NSMakeSize(MAX(fit.width, 440), fit.height)];
    [self.panel center];
    self.result = NSModalResponseCancel;
    [NSApp runModalForWindow:self.panel];
    [self.panel orderOut:nil];
    return self.result;
}
@end

static NSTextField *EditField(NSString *value) {
    NSTextField *f = [NSTextField textFieldWithString:value ?: @""];
    f.lineBreakMode = NSLineBreakByTruncatingHead;
    return f;
}

#pragma mark - 雲端設定

// 一個雲端空間的輸入列：編號、顯示名稱、網址、連線測試、官方測試伺服器、移除，下方是測試結果
@interface N2CloudProfileRow : NSStackView
@property (nonatomic, strong) N2CloudProfile *profile;
@property (nonatomic, strong) NSTextField *nameField, *urlField, *status;
@property (nonatomic, strong) NSButton *test;
@property (nonatomic, copy) NSString *testedPath;   // 測試結果對應的網址（網址改過就不顯示）
@end
@implementation N2CloudProfileRow
@end

@interface N2CloudSetup : NSObject <NSWindowDelegate, NSTextFieldDelegate>
@end

@interface N2CloudFlippedStack : NSStackView
@end
@implementation N2CloudFlippedStack
- (BOOL)isFlipped { return YES; }
@end

@implementation N2CloudSetup {
    NSPanel *_panel;
    NSStackView *_list;
    NSButton *_add;
    NSMutableArray<N2CloudProfileRow *> *_rows;
    BOOL _closed;
}

static NSButton *SmallButton(NSString *zh, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:N2L(zh) target:target action:action];
    [b setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [b setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    return b;
}

- (N2CloudProfileRow *)rowFor:(N2CloudProfile *)profile {
    N2CloudProfileRow *row = [N2CloudProfileRow new];
    row.orientation = NSUserInterfaceLayoutOrientationVertical;
    row.alignment = NSLayoutAttributeLeading;
    row.spacing = 3;
    row.profile = profile;
    NSTextField *number = [NSTextField labelWithString:[NSString stringWithFormat:@"%02ld", (long)profile.slot]];
    number.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    [number.widthAnchor constraintEqualToConstant:20].active = YES;
    row.nameField = EditField(profile.name);
    row.nameField.placeholderString = N2L(@"顯示名稱");
    row.nameField.delegate = self;
    [row.nameField.widthAnchor constraintEqualToConstant:150].active = YES;
    row.urlField = EditField(profile.apiPath);
    row.urlField.placeholderString = @"https://example.org/exes/";
    row.urlField.delegate = self;
    [row.urlField.widthAnchor constraintGreaterThanOrEqualToConstant:260].active = YES;
    [row.urlField setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    row.test = SmallButton(@"連線測試", self, @selector(testPressed:));
    NSStackView *line = [NSStackView stackViewWithViews:@[number, row.nameField, row.urlField, row.test,
        SmallButton(@"官方測試伺服器", self, @selector(officialPressed:)), SmallButton(@"移除", self, @selector(removePressed:))]];
    line.spacing = 6;
    row.status = [NSTextField labelWithString:@""];
    row.status.font = [NSFont systemFontOfSize:11];
    row.status.textColor = NSColor.secondaryLabelColor;
    row.status.selectable = YES;
    [row.status setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *statusLine = [NSStackView stackViewWithViews:@[row.status]];
    statusLine.edgeInsets = NSEdgeInsetsMake(0, 28, 0, 0);
    [row addArrangedSubview:line];
    [row addArrangedSubview:statusLine];
    [line.widthAnchor constraintEqualToAnchor:row.widthAnchor].active = YES;
    [statusLine.widthAnchor constraintLessThanOrEqualToAnchor:row.widthAnchor].active = YES;
    return row;
}

- (void)insertRow:(N2CloudProfileRow *)row at:(NSUInteger)index {
    [_rows insertObject:row atIndex:index];
    [_list insertArrangedSubview:row atIndex:(NSInteger)index];
    [row.widthAnchor constraintEqualToAnchor:_list.widthAnchor].active = YES;
    _add.enabled = _rows.count < (NSUInteger)maxProfiles;
}

- (void)focus:(NSTextField *)field {
    [_panel layoutIfNeeded];
    [field scrollRectToVisible:NSInsetRect(field.bounds, 0, -30)];
    [_panel makeFirstResponder:field];
}

// 空著的最小編號
- (N2CloudProfileRow *)addEmptyRow {
    for (NSInteger slot = 1; slot <= maxProfiles; ++slot) {
        NSUInteger at = 0;
        while (at < _rows.count && _rows[at].profile.slot < slot) ++at;
        if (at < _rows.count && _rows[at].profile.slot == slot) continue;
        N2CloudProfile *p = [N2CloudProfile new];
        p.slot = slot;
        N2CloudProfileRow *row = [self rowFor:p];
        [self insertRow:row at:at];
        return row;
    }
    return nil;
}

- (IBAction)addPressed:(id)sender {
    N2CloudProfileRow *row = [self addEmptyRow];
    if (row) [self focus:row.nameField];
}

- (N2CloudProfileRow *)rowContaining:(NSView *)view {
    for (NSView *v = view; v; v = v.superview) if ([v isKindOfClass:N2CloudProfileRow.class]) return (N2CloudProfileRow *)v;
    return nil;
}

- (IBAction)removePressed:(NSButton *)sender {
    N2CloudProfileRow *row = [self rowContaining:sender];
    NSUInteger index = [_rows indexOfObjectIdenticalTo:row];
    if (index == NSNotFound) return;
    [_rows removeObjectAtIndex:index];
    [row removeFromSuperview];
    _add.enabled = YES;
    if (!_rows.count) [self addEmptyRow];
    [self focus:_rows[MIN(index, _rows.count - 1)].nameField];
}

- (IBAction)officialPressed:(NSButton *)sender {
    N2CloudProfileRow *row = [self rowContaining:sender];
    if (!Trim(row.nameField.stringValue).length) row.nameField.stringValue = N2L(@"官方測試伺服器");
    row.urlField.stringValue = @(officialTestEndpoint);
    [self clearResult:row];
    [self focus:row.urlField];
}

- (void)clearResult:(N2CloudProfileRow *)row {
    row.testedPath = nil;
    row.status.stringValue = @"";
}

- (void)controlTextDidChange:(NSNotification *)n {
    N2CloudProfileRow *row = [self rowContaining:n.object];
    if (n.object == row.urlField) [self clearResult:row];
}

// 在背景測試目前輸入的網址（儲存前也能用）：API 版本、單檔上限、根目錄能否讀取
- (IBAction)testPressed:(NSButton *)sender {
    N2CloudProfileRow *row = [self rowContaining:sender];
    NSString *path = row.urlField.stringValue;
    row.testedPath = path;
    Location loc;
    try { loc = LocationFor(path); }
    catch (const Issue &issue) { row.status.stringValue = IssueText(issue); return; }
    row.status.stringValue = N2L(@"連線中…");
    row.test.enabled = NO;
    __block NSString *text = nil;
    InBackground(^{
        try {
            NSDictionary *ping = JsonResult(Request(loc, @"ping"));
            NSDictionary *root = JsonResult(Request(loc, @"list&folder=root"));
            if (![root[@"files"] isKindOfClass:NSArray.class] || ![root[@"folders"] isKindOfClass:NSArray.class])
                Fail(@"伺服器回應有誤或未完成操作。");
            text = [NSString stringWithFormat:@"%@  %@ %llu  ·  %@ %llu B", N2L(@"已連線至 Notepad2XS 雲端 API。"),
                    N2L(@"API 版本"), Number(ping, @"api_version"), N2L(@"單檔上傳上限"), Number(ping, @"max_upload_bytes")];
        } catch (const Issue &issue) { text = IssueText(issue); }
    }, ^{
        if (self->_closed) return;
        row.test.enabled = YES;
        if ([row.testedPath isEqualToString:path]) row.status.stringValue = text;   // 測試期間網址沒有改過才顯示
    });
}

- (IBAction)okPressed:(id)sender {
    NSMutableArray<N2CloudProfile *> *profiles = [NSMutableArray array];
    NSArray<N2CloudProfile *> *before = ReadProfiles();
    for (N2CloudProfileRow *row in _rows) {
        NSString *name = Trim(row.nameField.stringValue), *url = Trim(row.urlField.stringValue);
        if (!name.length && !url.length) continue;
        if (!name.length) { [self focus:row.nameField]; N2CloudMessage(_panel, N2L(@"請輸入雲端空間的顯示名稱。")); return; }
        N2CloudProfile *p = [N2CloudProfile new];
        p.slot = row.profile.slot;
        p.name = name;
        try { p.apiPath = LocationFor(url).base; }
        catch (const Issue &issue) { [self focus:row.urlField]; ShowIssue(issue); return; }
        // 網址沒變：保留最近另存的資料夾
        for (N2CloudProfile *old in before)
            if (old.slot == p.slot && SameBase(old.apiPath, p.apiPath)) p.lastSaveFolder = old.lastSaveFolder;
        [profiles addObject:p];
    }
    WriteProfiles(profiles);
    if (profiles.count) [NSUserDefaults.standardUserDefaults setInteger:profiles[ActiveProfileIndex(profiles)].slot forKey:kCloudActiveKey];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:kCloudActiveKey];
    EndModal(NSModalResponseOK);
}
- (IBAction)cancelPressed:(id)sender { EndModal(NSModalResponseCancel); }
- (BOOL)windowShouldClose:(NSWindow *)w { [self cancelPressed:nil]; return NO; }

- (void)run {
    _rows = [NSMutableArray array];
    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 900, 330)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                          backing:NSBackingStoreBuffered defer:NO];
    _panel.title = N2L(@"雲端設定");
    _panel.delegate = self;
    _panel.releasedWhenClosed = NO;
    _panel.minSize = NSMakeSize(820, 260);
    NSTextField *hint = [NSTextField wrappingLabelWithString:
        N2L(@"輸入放置 notepad2xs_cloud_fils_system.php 的資料夾網址，程式會自動補上 PHP 檔名。")];
    _list = [N2CloudFlippedStack new];
    _list.orientation = NSUserInterfaceLayoutOrientationVertical;
    _list.alignment = NSLayoutAttributeLeading;
    _list.spacing = 8;
    _list.edgeInsets = NSEdgeInsetsMake(4, 0, 4, 0);
    _list.translatesAutoresizingMaskIntoConstraints = NO;
    NSScrollView *scroll = [NSScrollView new];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.documentView = _list;
    _add = SmallButton(@"新增雲端空間", self, @selector(addPressed:));
    NSButton *ok = SmallButton(@"確定", self, @selector(okPressed:)), *cancel = SmallButton(@"取消", self, @selector(cancelPressed:));
    ok.keyEquivalent = @"\r";
    cancel.keyEquivalent = @"\e";
    NSView *content = _panel.contentView;
    for (NSView *v in @[hint, scroll, _add, ok, cancel]) { v.translatesAutoresizingMaskIntoConstraints = NO; [content addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [hint.topAnchor constraintEqualToAnchor:content.topAnchor constant:14],
        [hint.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18],
        [hint.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18],
        [scroll.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:8],
        [scroll.leadingAnchor constraintEqualToAnchor:hint.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:hint.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:ok.topAnchor constant:-12],
        [_list.topAnchor constraintEqualToAnchor:scroll.contentView.topAnchor],
        [_list.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor],
        [_list.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor],
        [_add.leadingAnchor constraintEqualToAnchor:hint.leadingAnchor],
        [_add.centerYAnchor constraintEqualToAnchor:ok.centerYAnchor],
        [ok.trailingAnchor constraintEqualToAnchor:hint.trailingAnchor],
        [ok.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14],
        [cancel.trailingAnchor constraintEqualToAnchor:ok.leadingAnchor constant:-8],
        [cancel.centerYAnchor constraintEqualToAnchor:ok.centerYAnchor],
    ]];
    for (N2CloudProfile *p in ReadProfiles()) [self insertRow:[self rowFor:p] at:_rows.count];
    if (!_rows.count) [self addEmptyRow];
    [_panel center];
    [self focus:_rows[0].nameField];
    [NSApp runModalForWindow:_panel];
    _closed = YES;
    [_panel orderOut:nil];
}
@end

namespace {
// 雲端設定與雲端檔案視窗同時只能有一個
struct ModalGuard {
    static bool active;
    bool entered = false;
    ModalGuard() { if (active || NSApp.modalWindow) NSBeep(); else entered = active = true; }
    ~ModalGuard() { if (entered) active = false; }
};
bool ModalGuard::active = false;
}

void N2CloudShowSettings(NSWindow *parent) {
    ModalGuard guard;
    if (guard.entered) [[N2CloudSetup new] run];
}

#pragma mark - 資料夾

@interface N2CloudFolder : NSObject
@property (nonatomic, copy) NSString *folderID, *parent, *name, *path;
@end
@implementation N2CloudFolder
@end

typedef NSDictionary<NSString *, N2CloudFolder *> N2CloudFolders;

namespace {
N2CloudFolders *ReadFolders(NSDictionary *result) {
    id list = result[@"folders"];
    if (!list) Fail(@"請更新伺服器上的 Notepad2XS 雲端 PHP。");
    if (![list isKindOfClass:NSArray.class] || [list count] > 1000) Fail(@"伺服器回應有誤或未完成操作。");
    NSMutableDictionary *folders = [NSMutableDictionary dictionary];
    N2CloudFolder *root = [N2CloudFolder new];
    root.folderID = @"root"; root.parent = @""; root.name = @""; root.path = N2L(@"根目錄");
    folders[@"root"] = root;
    for (id value in list) {
        if (![value isKindOfClass:NSDictionary.class]) Fail(@"伺服器回應有誤或未完成操作。");
        N2CloudFolder *f = [N2CloudFolder new];
        f.folderID = String(value, @"id");
        f.parent = String(value, @"parent");
        f.name = String(value, @"name");
        if (!ValidId(f.folderID) || !ValidFolder(f.parent) || !ValidName(f.name) || folders[f.folderID])
            Fail(@"伺服器回應有誤或未完成操作。");
        folders[f.folderID] = f;
    }
    for (N2CloudFolder *f in folders.allValues) {
        if ([f.folderID isEqualToString:@"root"]) continue;
        NSString *parent = f.folderID, *path = @"";
        for (int depth = 0; ![parent isEqualToString:@"root"]; ++depth) {
            N2CloudFolder *part = folders[parent];
            if (depth == 16 || !part) Fail(@"伺服器回應有誤或未完成操作。");
            path = path.length ? [NSString stringWithFormat:@"%@ / %@", part.name, path] : part.name;
            parent = part.parent;
        }
        f.path = path;
    }
    return folders;
}

bool IsWithinFolder(N2CloudFolders *folders, NSString *candidate, NSString *ancestor) {
    for (int guard = 0; guard < 32; ++guard) {
        if ([candidate isEqualToString:ancestor]) return true;
        if ([candidate isEqualToString:@"root"] || !folders[candidate]) return false;
        candidate = folders[candidate].parent;
    }
    return false;
}

// 資料夾選單：根目錄在最前面，其他依路徑排序
NSPopUpButton *FolderPopup(N2CloudFolders *folders, NSString *selected, NSString *exclude) {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 300, 26) pullsDown:NO];
    NSMutableArray<N2CloudFolder *> *ordered = [NSMutableArray array];
    for (N2CloudFolder *f in folders.allValues)
        if (!exclude.length || !IsWithinFolder(folders, f.folderID, exclude)) [ordered addObject:f];
    [ordered sortUsingComparator:^NSComparisonResult(N2CloudFolder *a, N2CloudFolder *b) {
        BOOL ra = [a.folderID isEqualToString:@"root"], rb = [b.folderID isEqualToString:@"root"];
        if (ra != rb) return ra ? NSOrderedAscending : NSOrderedDescending;
        return [a.path localizedStandardCompare:b.path];
    }];
    for (N2CloudFolder *f in ordered) {
        [p addItemWithTitle:@""];
        p.lastItem.title = f.path;
        p.lastItem.representedObject = f.folderID;
        if ([f.folderID isEqualToString:selected]) [p selectItem:p.lastItem];
    }
    return p;
}

// 輸入檔名或資料夾名稱；取消回傳 nil
// allowSuffix：輸入時可包含 .x60（新增加密檔）
NSString *AskName(NSString *title, NSString *initial, bool isFile, bool allowSuffix = false) {
    N2CloudForm *f = [N2CloudForm formWithTitle:title];
    NSTextField *field = EditField(initial);
    [f addLabel:N2L(@"檔名") field:field suffix:isFile ? @".x60" : nil];
    [f addButton:N2L(@"確定") code:NSModalResponseOK key:@"\r"];
    [f addButton:N2L(@"取消") code:NSModalResponseCancel key:@"\e"];
    f.validate = ^BOOL(NSInteger code) {
        if (code != NSModalResponseOK) return YES;
        if (allowSuffix) field.stringValue = WithoutX60(field.stringValue);
        if (ValidName(field.stringValue)) return YES;
        N2CloudMessage(nil, N2L(@"請輸入有效檔名並省略 .x60 副檔名。"));
        return NO;
    };
    [f.panel makeFirstResponder:field];
    return [f run] == NSModalResponseOK ? field.stringValue : nil;
}

struct Destination { NSString *folder = @"root"; NSString *name = @""; };

bool ChooseDestination(NSString *title, N2CloudFolders *folders, Destination &value) {
    N2CloudForm *f = [N2CloudForm formWithTitle:title];
    NSPopUpButton *popup = FolderPopup(folders, value.folder, nil);
    NSTextField *field = EditField(value.name);
    [f addLabel:N2L(@"資料夾") field:popup suffix:nil];
    [f addLabel:N2L(@"檔名") field:field suffix:@".x60"];
    [f addButton:N2L(@"確定") code:NSModalResponseOK key:@"\r"];
    [f addButton:N2L(@"取消") code:NSModalResponseCancel key:@"\e"];
    f.validate = ^BOOL(NSInteger code) {
        if (code != NSModalResponseOK || (popup.selectedItem && ValidName(field.stringValue))) return YES;
        N2CloudMessage(nil, N2L(@"請輸入有效檔名並省略 .x60 副檔名。"));
        return NO;
    };
    [f.panel makeFirstResponder:field];
    if ([f run] != NSModalResponseOK) return false;
    value.folder = popup.selectedItem.representedObject;
    value.name = field.stringValue;
    return true;
}

bool PickFolder(NSString *title, N2CloudFolders *folders, NSString **destination, NSString *exclude) {
    N2CloudForm *f = [N2CloudForm formWithTitle:title];
    NSPopUpButton *popup = FolderPopup(folders, *destination, exclude);
    [f addLabel:N2L(@"資料夾") field:popup suffix:nil];
    [f addButton:N2L(@"確定") code:NSModalResponseOK key:@"\r"];
    [f addButton:N2L(@"取消") code:NSModalResponseCancel key:@"\e"];
    if ([f run] != NSModalResponseOK || !popup.selectedItem) return false;
    *destination = popup.selectedItem.representedObject;
    return true;
}

bool ConfirmDelete(NSString *title, NSString *prompt, NSString *name) {
    NSAlert *a = [NSAlert new];
    a.alertStyle = NSAlertStyleWarning;
    a.messageText = title;
    a.informativeText = [NSString stringWithFormat:@"%@\n\n%@", prompt, name];
    [a addButtonWithTitle:N2L(@"刪除")];
    [a addButtonWithTitle:N2L(@"取消")];
    a.buttons[1].keyEquivalent = @"\e";
    a.buttons[0].keyEquivalent = @"";
    a.buttons[1].keyEquivalent = @"\r";   // 預設按鈕是「取消」（與 Windows 版相同）
    return [a runModal] == NSAlertFirstButtonReturn;
}

void ShowText(NSString *title, NSString *text) {
    N2CloudForm *f = [N2CloudForm formWithTitle:title];
    [f addText:text];
    [f addButton:N2L(@"確定") code:NSModalResponseOK key:@"\r"];
    [f run];
}

enum class SaveOutcome { Saved, Retry, Cancel };

// 上傳：同名時確認覆蓋（是＝覆蓋、否＝重新選擇、取消＝放棄）
SaveOutcome SaveNewTarget(NSString *title, const Location &loc, const Destination &target, NSData *bytes, N2CloudFile **saved) {
    NSString *query = NamedQuery(target.folder, target.name);
    try {
        *saved = MetadataFile(loc, Upload(loc, query, nil, bytes));
        return SaveOutcome::Saved;
    } catch (const Issue &issue) {
        if (issue.status != 409 || ![issue.text isEqualToString:N2L(@"雲端已有同名檔案。")]) throw;
    }
    N2CloudFile *existing = MetadataFile(loc, JsonResult(Request(loc, [@"stat&" stringByAppendingString:query])));
    NSAlert *a = [NSAlert new];
    a.alertStyle = NSAlertStyleWarning;
    a.messageText = title;
    a.informativeText = [NSString stringWithFormat:@"%@\n\n%@", N2L(@"要覆蓋這份雲端檔案嗎？"), existing.title];
    [a addButtonWithTitle:N2L(@"覆蓋")];
    [a addButtonWithTitle:N2L(@"重新選擇")];
    [a addButtonWithTitle:N2L(@"取消")];
    a.buttons[0].keyEquivalent = @"";
    a.buttons[1].keyEquivalent = @"\r";
    NSModalResponse r = [a runModal];
    if (r == NSAlertThirdButtonReturn) return SaveOutcome::Cancel;
    if (r != NSAlertFirstButtonReturn) return SaveOutcome::Retry;
    N2CloudFile *updated = MetadataFile(loc, Upload(loc, query, existing.revision, bytes));
    if (![updated.fileID isEqualToString:existing.fileID]) Fail(@"伺服器回應有誤或未完成操作。");
    *saved = updated;
    return SaveOutcome::Saved;
}

NSData *ReadX60(NSURL *url) {
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil];
    if (!attrs) Fail(@"無法讀取本機檔案。");
    unsigned long long size = attrs.fileSize;
    if (size < 203) Fail(@"檔案內容不符合 X60 格式。");
    if (size > cipherLimit) Fail(@"檔案超過可處理的大小。");
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
    if (!data) Fail(@"無法讀取本機檔案。");
    if (!N2CloudCanSaveX60(data)) Fail(@"檔案內容不符合 X60 格式。");
    return data;
}

bool HasX60Extension(NSString *name) { return name && hasX60Extension(U16(name)); }
}

#pragma mark - 存檔、逐檔設定

BOOL N2CloudCreate(NSWindow *parent, N2CloudFile *file, NSData *cipher) {
    try {
        Location loc = LocationOf(file);
        NSString *name = file.name;
        for (;;) {
            try {
                N2CloudFile *created = MetadataFile(loc, Upload(loc, NamedQuery(file.folder, name), nil, cipher));
                if (![created.folder isEqualToString:file.folder]) Fail(@"伺服器回應有誤或未完成操作。");
                file.fileID = created.fileID;
                file.name = created.name;
                file.title = created.title;
                file.revision = created.revision;
                return YES;
            } catch (const Issue &issue) {
                if (issue.status != 409 || ![issue.text isEqualToString:N2L(@"雲端已有同名檔案。")]) throw;
            }
            N2CloudMessage(parent, N2L(@"雲端已有同名檔案。"));
            name = AskName(N2L(@"更名"), name, true, true);
            if (!name) return NO;
        }
    } catch (const Issue &issue) {
        ShowIssue(issue);
    }
    return NO;
}

BOOL N2CloudUpload(NSWindow *parent, N2CloudFile *file, NSData *cipher) {
    try {
        N2CloudFile *updated = MetadataFile(LocationOf(file), Upload(LocationOf(file), [@"id=" stringByAppendingString:file.fileID], file.revision, cipher));
        if (![updated.fileID isEqualToString:file.fileID]) Fail(@"伺服器回應有誤或未完成操作。");
        file.name = updated.name;
        file.folder = updated.folder;
        file.title = updated.title;
        file.revision = updated.revision;
        return YES;
    } catch (const Issue &issue) {
        ShowIssue(issue);
    }
    return NO;
}

NSData *N2CloudLoadState(NSWindow *parent, N2CloudFile *file) {
    try {
        NSDictionary *r = JsonResult(Request(LocationOf(file), [NSString stringWithFormat:@"prefs_get&id=%@&revision=%@", file.fileID, file.revision]));
        NSString *state = String(r, @"state");
        NSString *revision = String(r, @"prefs_revision");
        NSData *bytes = [state dataUsingEncoding:NSUTF8StringEncoding];
        if (bytes.length > 1048576 || !ValidRevision(revision)) Fail(@"伺服器回應有誤或未完成操作。");
        file.prefsState = bytes;
        file.prefsRevision = revision;
        return bytes;
    } catch (const Issue &) {
        N2CloudMessage(parent, N2L(@"無法讀取這份雲端檔案的逐檔設定。"));
    }
    return nil;
}

BOOL N2CloudSaveState(NSWindow *parent, N2CloudFile *file, NSData *state) {
    if (!file.prefsRevision.length || !state) return NO;
    if ([state isEqualToData:file.prefsState ?: [NSData data]]) return YES;
    try {
        NSString *q = [NSString stringWithFormat:@"prefs_set&id=%@&revision=%@&prefs_revision=%@", file.fileID, file.revision, file.prefsRevision];
        NSDictionary *r = JsonResult(Request(LocationOf(file), q, YES, state, @"text/plain; charset=US-ASCII"));
        NSString *revision = String(r, @"prefs_revision");
        if (!ValidRevision(revision)) Fail(@"伺服器回應有誤或未完成操作。");
        file.prefsRevision = revision;
        file.prefsState = state;
        return YES;
    } catch (const Issue &issue) {
        if (gTerminating) return NO;
        BOOL conflict = [issue.text isEqualToString:N2L(@"雲端檔案或逐檔設定已更新，這次逐檔設定未寫入。")] ||
                        [issue.text isEqualToString:N2L(@"雲端檔案在開啟後已變更。請重新開啟並比對內容。")];
        N2CloudMessage(parent, conflict ? N2L(@"雲端檔案或逐檔設定已更新，這次逐檔設定未寫入。")
                                        : N2L(@"無法儲存此檔案的個別設定。本次開啟期間仍會套用。"));
    }
    return NO;
}

#pragma mark - 雲端檔案視窗

@interface N2CloudItem : NSObject
@property (nonatomic) BOOL isFolder;
@property (nonatomic, copy) NSString *itemID, *name, *parent;
@property (nonatomic) uint64_t size, modified;
@property (nonatomic) int syntax;
@end
@implementation N2CloudItem
@end

// 一次讀取的結果（在背景讀取，回到主執行緒套用）
@interface N2CloudListing : NSObject
@property (nonatomic, strong) N2CloudFolders *folders;
@property (nonatomic, strong) NSArray<N2CloudItem *> *rows;
@end
@implementation N2CloudListing
@end

// 資料夾樹的節點：每個雲端空間一個根節點，只有目前選取的空間有子資料夾
@interface N2CloudNode : NSObject
@property (nonatomic) NSUInteger profile;
@property (nonatomic, copy) NSString *folderID, *title;
@property (nonatomic, strong) NSMutableArray<N2CloudNode *> *children;
@end
@implementation N2CloudNode
- (BOOL)isRoot { return [self.folderID isEqualToString:@"root"]; }
@end

static N2CloudListing *ReadListing(const Location &loc, int sort, bool ascending) {
    NSString *q = [NSString stringWithFormat:@"list&all=1&sort=%s&order=%@", serverSort(sort), ascending ? @"asc" : @"desc"];
    NSDictionary *result = JsonResult(Request(loc, q));
    N2CloudListing *listing = [N2CloudListing new];
    listing.folders = ReadFolders(result);
    NSArray *values = result[@"files"];
    if (![values isKindOfClass:NSArray.class] || values.count > 10000) Fail(@"伺服器回應有誤或未完成操作。");
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:values.count];
    for (NSDictionary *o in values) {
        if (![o isKindOfClass:NSDictionary.class]) Fail(@"伺服器回應有誤或未完成操作。");
        N2CloudItem *r = [N2CloudItem new];
        r.itemID = String(o, @"id");
        r.name = String(o, @"name");
        r.parent = String(o, @"folder");
        r.size = Number(o, @"size_bytes");
        r.modified = Number(o, @"modified_at");
        id syntax = o[@"syntax"];
        r.syntax = [syntax isKindOfClass:NSNumber.class] && [syntax intValue] > 0 && [syntax intValue] <= 65535 ? [syntax intValue] : 0;
        if (!ValidId(r.itemID) || !ValidName(r.name) || !listing.folders[r.parent]) Fail(@"伺服器回應有誤或未完成操作。");
        [rows addObject:r];
    }
    listing.rows = rows;
    return listing;
}

// 圖示檢視的項目
@interface N2CloudIconItem : NSCollectionViewItem
@end
@implementation N2CloudIconItem
- (void)loadView {
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 112, 96)];
    v.wantsLayer = YES;
    v.layer.cornerRadius = 6;
    NSImageView *image = [NSImageView imageViewWithImage:[NSImage imageNamed:NSImageNameFolder]];
    image.frame = NSMakeRect(32, 40, 48, 48);
    image.imageScaling = NSImageScaleProportionallyUpOrDown;
    NSTextField *label = [NSTextField wrappingLabelWithString:@""];
    label.frame = NSMakeRect(4, 2, 104, 36);
    label.alignment = NSTextAlignmentCenter;
    label.font = [NSFont systemFontOfSize:11];
    label.maximumNumberOfLines = 2;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [v addSubview:image];
    [v addSubview:label];
    self.view = v;
    self.imageView = image;
    self.textField = label;
}
- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    self.view.layer.backgroundColor = selected ? NSColor.selectedContentBackgroundColor.CGColor : NSColor.clearColor.CGColor;
    self.textField.textColor = selected ? NSColor.alternateSelectedControlTextColor : NSColor.labelColor;
}
@end

@class N2CloudBrowser;

static NSTableCellView *TextCell(NSString *ident) {
    NSTableCellView *cell = [NSTableCellView new];
    cell.identifier = ident;
    NSTextField *text = [NSTextField labelWithString:@""];
    text.lineBreakMode = NSLineBreakByTruncatingTail;
    text.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:text];
    cell.textField = text;
    NSLayoutConstraint *leading = [text.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2];
    leading.priority = NSLayoutPriorityDefaultHigh;   // 有圖示時讓位
    [NSLayoutConstraint activateConstraints:@[leading,
        [text.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
        [text.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor]]];
    return cell;
}

static NSTableCellView *IconCell(NSString *ident) {
    NSTableCellView *cell = TextCell(ident);
    NSImageView *image = [NSImageView new];
    image.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:image];
    cell.imageView = image;
    [NSLayoutConstraint activateConstraints:@[
        [image.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
        [image.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [image.widthAnchor constraintEqualToConstant:16],
        [image.heightAnchor constraintEqualToConstant:16],
        [cell.textField.leadingAnchor constraintEqualToAnchor:image.trailingAnchor constant:5]]];
    return cell;
}

// 表格：Return 開啟、F2 更名、Delete 刪除、F5 重新整理、⌥↑／⌘↑ 上一層
@interface N2CloudTable : NSTableView
@property (nonatomic, weak) N2CloudBrowser *browser;
@end
@interface N2CloudCollection : NSCollectionView
@property (nonatomic, weak) N2CloudBrowser *browser;
@end
// 資料夾樹：右鍵選單以點到的節點為準（不改變目前選取）
@interface N2CloudTree : NSOutlineView
@property (nonatomic, weak) N2CloudBrowser *browser;
@end

@interface N2CloudBrowser : NSObject <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate,
                                      NSCollectionViewDataSource, NSCollectionViewDelegate, NSSearchFieldDelegate,
                                      NSOutlineViewDataSource, NSOutlineViewDelegate, NSSplitViewDelegate>
- (BOOL)handleKey:(NSEvent *)e;
- (BOOL)handleNavigationKey:(NSEvent *)e;
- (NSMenu *)menuForNode:(N2CloudNode *)node;
- (void)openSelected;
- (NSMenu *)menuForItem:(N2CloudItem *)item;
- (N2CloudItem *)itemAtRow:(NSInteger)row;
- (NSDragOperation)validateDropFor:(NSArray<NSURL *> *)urls;
- (void)uploadDropped:(NSArray<NSURL *> *)urls toFolder:(NSString *)folder;
@end

@implementation N2CloudTable
- (void)keyDown:(NSEvent *)e { if (![self.browser handleKey:e]) [super keyDown:e]; }
- (NSMenu *)menuForEvent:(NSEvent *)e {
    NSInteger row = [self rowAtPoint:[self convertPoint:e.locationInWindow fromView:nil]];
    if (row >= 0) [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    else [self deselectAll:nil];
    return [self.browser menuForItem:[self.browser itemAtRow:row]];
}
@end

@implementation N2CloudTree
- (void)keyDown:(NSEvent *)e { if (![self.browser handleNavigationKey:e]) [super keyDown:e]; }
- (NSMenu *)menuForEvent:(NSEvent *)e {
    NSInteger row = [self rowAtPoint:[self convertPoint:e.locationInWindow fromView:nil]];
    return row >= 0 ? [self.browser menuForNode:[self itemAtRow:row]] : nil;
}
@end

@implementation N2CloudCollection
- (void)keyDown:(NSEvent *)e { if (![self.browser handleKey:e]) [super keyDown:e]; }
- (void)mouseDown:(NSEvent *)e {
    [super mouseDown:e];
    if (e.clickCount == 2 && self.selectionIndexPaths.count) [self.browser openSelected];
}
- (NSMenu *)menuForEvent:(NSEvent *)e {
    NSIndexPath *p = [self indexPathForItemAtPoint:[self convertPoint:e.locationInWindow fromView:nil]];
    self.selectionIndexPaths = p ? [NSSet setWithObject:p] : [NSSet set];
    return [self.browser menuForItem:p ? [self.browser itemAtRow:p.item] : nil];
}
@end

@implementation N2CloudBrowser {
    Location _loc;
    N2CloudFolders *_folders;
    NSArray<N2CloudItem *> *_rows;      // 所有檔案（伺服器回傳）
    NSArray<N2CloudItem *> *_visible;   // 目前顯示的項目（資料夾在前）
    NSString *_folder;
    ColumnSettings _columns;
    BOOL _icons, _busy;
    NSArray<N2CloudProfile *> *_profiles;
    NSUInteger _active;                                      // 目前顯示的空間
    NSMutableDictionary<NSNumber *, id> *_tasks;             // 讀取中＝NSNull；讀完等待套用＝N2CloudListing 或錯誤訊息
    NSString *_connection;                                   // 連線中或連線失敗的說明
    NSMutableArray<NSString *> *_history;                    // 瀏覽紀錄（後退／前進）
    NSInteger _historyIndex;
    NSArray<N2CloudNode *> *_roots;
    BOOL _navigating, _closed, _searchPathVisible, _treeVisible;
    CGFloat _treeWidth;
    N2CloudTree *_tree;
    NSScrollView *_treeScroll;
    NSSplitView *_split;
    NSPopUpButton *_picker;                                  // 資料夾樹收起時用來切換空間
    NSTextField *_saveName;                                  // 另存模式
    N2CloudSaveRequest *_save;
    NSPanel *_panel;
    N2CloudTable *_table;
    NSScrollView *_tableScroll, *_iconScroll;
    N2CloudCollection *_collection;
    NSPathControl *_path;
    NSArray<NSString *> *_pathIDs;
    NSSearchField *_search;
    NSButton *_searchAll, *_up, *_back, *_forward, *_treeToggle, *_open, *_newFolder, *_upload, *_refresh;
    NSPopUpButton *_view;
    NSTextField *_status;
    NSMutableDictionary<NSNumber *, NSImage *> *_syntaxIcons;
@public
    void (^_updateTab)(N2CloudFile *);
    N2CloudFile *_opened;
}

static NSString *ColumnTitle(NSInteger column) {
    static NSString *const titles[] = {@"檔名", @"類型", @"大小", @"最後修改時間", @"路徑", @"副檔名"};
    return N2L(titles[column]);
}

- (BOOL)isLoading { return _tasks[@(_active)] != nil; }
- (BOOL)isLoaded { return _folders.count > 0 && !self.isLoading; }

- (instancetype)initWithProfiles:(NSArray<N2CloudProfile *> *)profiles active:(NSUInteger)active save:(N2CloudSaveRequest *)save {
    if ((self = [super init])) {
        _profiles = profiles;
        _active = active;
        _save = save;
        _tasks = [NSMutableDictionary dictionary];
        _history = [NSMutableArray array];
        _roots = @[];
        _folder = @"root";
        _folders = @{};
        _rows = @[];
        _visible = @[];
        _syntaxIcons = [NSMutableDictionary dictionary];
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        _icons = [[d stringForKey:kCloudViewKey] isEqualToString:@"Icons"];
        // 設定值型別不對時（例如被改成文字）integerForKey 會盡量轉換，不會丟出例外
        BOOL hasVisible = [d objectForKey:kCloudColumnsVisibleKey] != nil, hasSort = [d objectForKey:kCloudSortKey] != nil;
        _columns = readColumnSettings(hasVisible ? (long)[d integerForKey:kCloudColumnsVisibleKey] : (long)defaultVisibleColumns,
                                      [d stringForKey:kCloudColumnsOrderKey].UTF8String ?: "",
                                      [d stringForKey:kCloudColumnsWidthsKey].UTF8String ?: "",
                                      hasSort ? (long)[d integerForKey:kCloudSortKey] : defaultSort, [d boolForKey:kCloudSortAscendingKey]);
        _treeVisible = [d objectForKey:kCloudTreeVisibleKey] ? [d boolForKey:kCloudTreeVisibleKey] : YES;
        _treeWidth = [d objectForKey:kCloudTreeWidthKey] ? std::clamp([d doubleForKey:kCloudTreeWidthKey], 110.0, 2000.0) : 215;
        [self buildWindow];
    }
    return self;
}

#pragma mark 建立視窗

- (NSButton *)button:(NSString *)zh action:(SEL)action {
    NSButton *b = [NSButton buttonWithTitle:N2L(zh) target:self action:action];
    b.controlSize = NSControlSizeRegular;
    return b;
}

- (NSButton *)iconButton:(NSString *)symbol title:(NSString *)zh action:(SEL)action {
    NSString *title = N2L(zh);
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title];
    NSButton *b = image ? [NSButton buttonWithImage:image target:self action:action] : [NSButton buttonWithTitle:title target:self action:action];
    b.toolTip = title;
    return b;
}

- (void)buildWindow {
    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 980, 580)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                          backing:NSBackingStoreBuffered defer:NO];
    _panel.title = N2L(_save ? @"另存到雲端…" : @"雲端檔案");
    if ([_panel.title hasSuffix:@"…"]) _panel.title = [_panel.title substringToIndex:_panel.title.length - 1];
    _panel.delegate = self;
    _panel.releasedWhenClosed = NO;
    _panel.minSize = NSMakeSize(760, 400);
    _panel.frameAutosaveName = @"N2CloudFilesWindow";
    NSView *content = _panel.contentView;

    _up = [self iconButton:@"chevron.up" title:@"上一層" action:@selector(goUp:)];
    _back = [self iconButton:@"chevron.left" title:@"上一個" action:@selector(goBack:)];
    _forward = [self iconButton:@"chevron.right" title:@"下一個" action:@selector(goForward:)];
    _path = [NSPathControl new];
    _path.pathStyle = NSPathStyleStandard;
    _path.target = self;
    _path.action = @selector(pathClicked:);
    _path.focusRingType = NSFocusRingTypeNone;
    [_path setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    _search = [NSSearchField new];
    _search.placeholderString = N2L(@"搜尋檔名");
    _search.delegate = self;
    _search.sendsSearchStringImmediately = YES;
    [_search.widthAnchor constraintEqualToConstant:200].active = YES;
    _searchAll = [NSButton checkboxWithTitle:N2L(@"搜尋所有資料夾") target:self action:@selector(searchChanged:)];
    _view = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    [_view addItemWithTitle:N2L(@"檢視")];
    [_view addItemWithTitle:N2L(@"詳細資料")];
    [_view addItemWithTitle:N2L(@"圖示")];
    _view.itemArray[1].target = self; _view.itemArray[1].action = @selector(showDetails:);
    _view.itemArray[2].target = self; _view.itemArray[2].action = @selector(showIcons:);
    _treeToggle = [NSButton buttonWithTitle:N2L(@"資料夾樹") target:self action:@selector(toggleTree:)];
    [_treeToggle setButtonType:NSButtonTypePushOnPushOff];
    _treeToggle.state = _treeVisible ? NSControlStateValueOn : NSControlStateValueOff;
    _upload = [self button:@"上傳" action:@selector(uploadPressed:)];
    _newFolder = [self button:@"新增資料夾…" action:@selector(newFolderPressed:)];
    _refresh = [self button:@"重新整理" action:@selector(refreshPressed:)];
    NSStackView *top = [NSStackView stackViewWithViews:@[_back, _forward, _up, _path, _search]];
    NSView *toolSpacer = [NSView new];
    NSStackView *tools = [NSStackView stackViewWithViews:_save ? @[_treeToggle, _newFolder, _refresh, _view, toolSpacer, _searchAll]
                                                               : @[_treeToggle, _upload, _newFolder, _refresh, _view, toolSpacer, _searchAll]];
    for (NSStackView *bar in @[top, tools]) {
        bar.spacing = 8;
        [bar setHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        for (NSView *v in bar.arrangedSubviews) {
            if (v == _path || v == toolSpacer || v == _search) continue;
            [v setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
            [v setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        }
    }
    [_path setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [toolSpacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

    // 左側資料夾樹：每個雲端空間一個根節點
    _tree = [N2CloudTree new];
    _tree.browser = self;
    _tree.dataSource = self;
    _tree.delegate = self;
    _tree.headerView = nil;
    _tree.rowHeight = 22;
    _tree.indentationPerLevel = 14;
    _tree.allowsEmptySelection = YES;
    _tree.allowsMultipleSelection = NO;
    _tree.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    NSTableColumn *treeColumn = [[NSTableColumn alloc] initWithIdentifier:@"tree"];
    [_tree addTableColumn:treeColumn];
    _tree.outlineTableColumn = treeColumn;
    _treeScroll = [NSScrollView new];
    _treeScroll.documentView = _tree;
    _treeScroll.hasVerticalScroller = YES;
    _treeScroll.borderType = NSBezelBorder;
    _picker = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (N2CloudProfile *p in _profiles) { [_picker addItemWithTitle:@""]; _picker.lastItem.title = p.displayName; }
    _picker.target = self;
    _picker.action = @selector(pickerChanged:);

    // 詳細資料：可排序、可隱藏、可拖曳換序與調整寬度的欄位
    _table = [N2CloudTable new];
    _table.browser = self;
    _table.dataSource = self;
    _table.delegate = self;
    _table.allowsColumnReordering = YES;
    _table.allowsColumnResizing = YES;
    _table.allowsMultipleSelection = NO;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
    _table.doubleAction = @selector(tableDoubleClick:);
    _table.target = self;
    _table.style = NSTableViewStyleFullWidth;
    _table.rowHeight = 20;
    std::array<NSTableColumn *, columnCount> cols;
    for (NSInteger i = 0; i < (NSInteger)columnCount; ++i) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"%ld", (long)i]];
        c.title = ColumnTitle(i);
        c.width = _columns.widths[(size_t)i];
        c.minWidth = 32;
        c.maxWidth = 1200;
        c.hidden = !(_columns.visible & (1u << i));
        if (i == 2) c.headerCell.alignment = NSTextAlignmentRight;
        cols[(size_t)i] = c;
    }
    for (int index : _columns.order) [_table addTableColumn:cols[(size_t)index]];
    NSMenu *header = [NSMenu new];
    header.delegate = self;
    _table.headerView.menu = header;
    if (!_save) [_table registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    [_table setDraggingSourceOperationMask:NSDragOperationNone forLocal:NO];
    _tableScroll = [NSScrollView new];
    _tableScroll.documentView = _table;
    _tableScroll.hasVerticalScroller = YES;
    _tableScroll.hasHorizontalScroller = YES;
    _tableScroll.borderType = NSBezelBorder;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(columnsChanged:) name:NSTableViewColumnDidMoveNotification object:_table];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(columnsChanged:) name:NSTableViewColumnDidResizeNotification object:_table];

    // 圖示：大圖示排列，檔名在圖示下方
    NSCollectionViewFlowLayout *flow = [NSCollectionViewFlowLayout new];
    flow.itemSize = NSMakeSize(112, 96);
    flow.minimumInteritemSpacing = 8;
    flow.minimumLineSpacing = 8;
    flow.sectionInset = NSEdgeInsetsMake(10, 10, 10, 10);
    _collection = [N2CloudCollection new];
    _collection.browser = self;
    _collection.collectionViewLayout = flow;
    _collection.dataSource = self;
    _collection.delegate = self;
    _collection.selectable = YES;
    _collection.allowsMultipleSelection = NO;
    [_collection registerClass:N2CloudIconItem.class forItemWithIdentifier:@"icon"];
    if (!_save) [_collection registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    _collection.backgroundColors = @[NSColor.controlBackgroundColor];
    _iconScroll = [NSScrollView new];
    _iconScroll.documentView = _collection;
    _iconScroll.hasVerticalScroller = YES;
    _iconScroll.borderType = NSBezelBorder;

    _open = [self button:_save ? @"儲存" : @"開啟" action:_save ? @selector(savePressed:) : @selector(openPressed:)];
    _open.keyEquivalent = @"\r";
    NSButton *close = [self button:_save ? @"取消" : @"關閉" action:@selector(closePressed:)];
    close.keyEquivalent = @"\e";
    _status = [NSTextField labelWithString:@""];
    _status.textColor = NSColor.secondaryLabelColor;
    _status.font = [NSFont systemFontOfSize:11];
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    [_status setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *spacer = [NSView new];
    [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *bottom = [NSStackView stackViewWithViews:@[_status, spacer, close, _open]];
    bottom.spacing = 8;
    for (NSView *v in @[close, _open]) [v setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    // 右側：詳細資料與圖示重疊，依檢視模式顯示其中一個
    NSView *lists = [NSView new];
    for (NSScrollView *v in @[_tableScroll, _iconScroll]) {
        v.frame = lists.bounds;
        v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [lists addSubview:v];
    }
    _split = [NSSplitView new];
    _split.vertical = YES;
    _split.dividerStyle = NSSplitViewDividerStyleThin;
    _split.delegate = self;
    [_split addArrangedSubview:_treeScroll];
    [_split addArrangedSubview:lists];
    [_split setHoldingPriority:NSLayoutPriorityDefaultLow + 10 forSubviewAtIndex:0];   // 調整視窗大小時樹的寬度不變
    [_split setHoldingPriority:NSLayoutPriorityDefaultLow forSubviewAtIndex:1];

    NSStackView *body = [NSStackView stackViewWithViews:@[_picker, _split]];
    body.orientation = NSUserInterfaceLayoutOrientationVertical;
    body.alignment = NSLayoutAttributeLeading;
    body.spacing = 8;
    body.detachesHiddenViews = YES;
    [_split.widthAnchor constraintEqualToAnchor:body.widthAnchor].active = YES;
    [_split setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    if (_save) {
        _saveName = EditField(_save.initialName);
        _saveName.delegate = self;
        NSTextField *label = [NSTextField labelWithString:N2L(@"檔名")], *format = [NSTextField labelWithString:N2L(@"EXES 加密文件 (.x60)")];
        format.textColor = NSColor.secondaryLabelColor;
        NSStackView *nameRow = [NSStackView stackViewWithViews:@[label, _saveName, format]];
        nameRow.spacing = 8;
        [_saveName setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        for (NSView *v in @[label, format]) [v setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [body addArrangedSubview:nameRow];
        [nameRow.widthAnchor constraintEqualToAnchor:body.widthAnchor].active = YES;
    }

    for (NSView *v in @[top, tools, body, bottom]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:v];
        [v.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14].active = YES;
        [v.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-14].active = YES;
    }
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [tools.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:8],
        [body.topAnchor constraintEqualToAnchor:tools.bottomAnchor constant:8],
        [body.bottomAnchor constraintEqualToAnchor:bottom.topAnchor constant:-10],
        [bottom.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12],
    ]];
    [self applyViewMode];
    [self applyTreeVisibility];
    [self updateSortIndicator];
}

#pragma mark 資料夾樹

- (void)applyTreeVisibility {
    _treeScroll.hidden = !_treeVisible;
    _picker.hidden = _treeVisible;
    [_split adjustSubviews];
    if (_treeVisible) {
        [_panel layoutIfNeeded];
        [_split setPosition:_treeWidth ofDividerAtIndex:0];
    }
}

- (IBAction)toggleTree:(id)sender {
    if (_busy) { _treeToggle.state = _treeVisible ? NSControlStateValueOn : NSControlStateValueOff; return; }
    if (_treeVisible) _treeWidth = NSWidth(_treeScroll.frame);
    _treeVisible = !_treeVisible;
    _treeToggle.state = _treeVisible ? NSControlStateValueOn : NSControlStateValueOff;
    [self applyTreeVisibility];
}

- (CGFloat)splitView:(NSSplitView *)sv constrainMinCoordinate:(CGFloat)p ofSubviewAt:(NSInteger)i { return 110; }
- (CGFloat)splitView:(NSSplitView *)sv constrainMaxCoordinate:(CGFloat)p ofSubviewAt:(NSInteger)i { return MAX(110, NSWidth(sv.bounds) - 250); }

// 依目前的資料夾重建樹；保留展開狀態
- (void)rebuildTree {
    NSMutableSet *expanded = [NSMutableSet setWithObject:@"root"];
    for (NSInteger row = 0; row < _tree.numberOfRows; ++row) {
        N2CloudNode *n = [_tree itemAtRow:row];
        if ([_tree isItemExpanded:n]) [expanded addObject:n.folderID];
    }
    NSMutableDictionary<NSString *, N2CloudNode *> *nodes = [NSMutableDictionary dictionary];
    NSMutableArray *roots = [NSMutableArray array];
    for (NSUInteger i = 0; i < _profiles.count; ++i) {
        N2CloudNode *n = [N2CloudNode new];
        n.profile = i; n.folderID = @"root"; n.title = _profiles[i].displayName; n.children = [NSMutableArray array];
        [roots addObject:n];
        if (i == _active) nodes[@"root"] = n;
    }
    NSArray<N2CloudFolder *> *ordered = [_folders.allValues sortedArrayUsingComparator:^NSComparisonResult(N2CloudFolder *a, N2CloudFolder *b) {
        NSComparisonResult r = [a.name localizedStandardCompare:b.name];
        return r != NSOrderedSame ? r : [a.folderID compare:b.folderID];
    }];
    for (N2CloudFolder *f in ordered) {
        if (nodes[f.folderID]) continue;
        N2CloudNode *n = [N2CloudNode new];
        n.profile = _active; n.folderID = f.folderID; n.title = f.name; n.children = [NSMutableArray array];
        nodes[f.folderID] = n;
    }
    for (N2CloudFolder *f in ordered)
        if (f.parent.length) [nodes[f.parent].children addObject:nodes[f.folderID]];
    BOOL was = _navigating;
    _navigating = YES;
    _roots = roots;
    [_tree reloadData];
    std::function<void(N2CloudNode *)> expand = [&](N2CloudNode *n) {
        if (n.children.count && [expanded containsObject:n.folderID]) [self->_tree expandItem:n];
        for (N2CloudNode *c in n.children) expand(c);
    };
    if (nodes[@"root"]) expand(nodes[@"root"]);
    _navigating = was;
    [self selectTreeFolder];
}

static N2CloudNode *FindNode(N2CloudNode *n, NSString *folderID) {
    if ([n.folderID isEqualToString:folderID]) return n;
    for (N2CloudNode *c in n.children) if (N2CloudNode *f = FindNode(c, folderID)) return f;
    return nil;
}

- (void)selectTreeFolder {
    if (_active >= _roots.count) return;
    BOOL was = _navigating;
    _navigating = YES;
    N2CloudNode *node = FindNode(_roots[_active], _folder) ?: _roots[_active];
    NSMutableArray<N2CloudNode *> *chain = [NSMutableArray array];   // 由上而下展開到目前資料夾
    for (NSString *p = _folders[_folder].parent; p.length; p = _folders[p].parent)
        if (N2CloudNode *n = FindNode(_roots[_active], p)) [chain insertObject:n atIndex:0];
    for (N2CloudNode *n in chain) [_tree expandItem:n];
    NSInteger row = [_tree rowForItem:node];
    if (row >= 0) {
        [_tree selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
        [_tree scrollRowToVisible:row];
    }
    _navigating = was;
}

- (NSInteger)outlineView:(NSOutlineView *)v numberOfChildrenOfItem:(N2CloudNode *)n { return (NSInteger)(n ? n.children : _roots).count; }
- (id)outlineView:(NSOutlineView *)v child:(NSInteger)i ofItem:(N2CloudNode *)n { return (n ? n.children : _roots)[(NSUInteger)i]; }
- (BOOL)outlineView:(NSOutlineView *)v isItemExpandable:(N2CloudNode *)n { return n.children.count > 0; }
- (NSView *)outlineView:(NSOutlineView *)v viewForTableColumn:(NSTableColumn *)c item:(N2CloudNode *)n {
    NSTableCellView *cell = [v makeViewWithIdentifier:@"node" owner:self] ?: IconCell(@"node");
    cell.textField.stringValue = n.title ?: @"";
    cell.toolTip = n.isRoot && n.profile < _profiles.count ? _profiles[n.profile].apiPath : nil;
    cell.imageView.image = n.isRoot ? ([NSImage imageWithSystemSymbolName:@"cloud" accessibilityDescription:nil] ?: [NSImage imageNamed:NSImageNameNetwork])
                                    : [NSImage imageNamed:NSImageNameFolder];
    return cell;
}

- (void)outlineViewSelectionDidChange:(NSNotification *)n {
    if (_navigating || _busy) return;
    N2CloudNode *node = [_tree itemAtRow:_tree.selectedRow];
    if (!node) return;
    NSUInteger profile = node.profile;
    NSString *folder = node.folderID;
    OnMain(^{ [self openTreeProfile:profile folder:folder]; });   // 切換會重建樹：等選取事件結束後再做
}

- (void)openTreeProfile:(NSUInteger)profile folder:(NSString *)folder {
    if (_closed || _busy || profile >= _profiles.count) return;
    if (profile != _active) [self selectProfile:profile remember:YES];
    else if (![folder isEqualToString:_folder]) [self navigate:folder selecting:@""];
}

- (IBAction)pickerChanged:(id)sender {
    NSUInteger i = (NSUInteger)_picker.indexOfSelectedItem;
    if (_busy) { [_picker selectItemAtIndex:(NSInteger)_active]; return; }
    if (i < _profiles.count && i != _active) [self selectProfile:i remember:YES];
}

#pragma mark 切換空間與背景讀取

- (void)selectProfile:(NSUInteger)index remember:(BOOL)remember {
    N2CloudProfile *profile = _profiles[index];
    _active = index;
    _folders = @{};
    _rows = @[];
    _loc = {};
    [_history removeAllObjects];
    _historyIndex = 0;
    // 另存：原本就在這個空間的分頁從原資料夾開始，其他從最近另存的資料夾開始
    NSString *folder = profile.lastSaveFolder;
    if (_save.source && SameBase(profile.apiPath, _save.source.base)) folder = _save.source.folder;
    _folder = _save && ValidId(folder) ? folder : @"root";
    _searchAll.state = NSControlStateValueOff;
    _search.stringValue = @"";
    [_picker selectItemAtIndex:(NSInteger)index];
    [self rebuildTree];
    [self updateBreadcrumb];
    [self render:@""];
    if (remember && profile.slot) [NSUserDefaults.standardUserDefaults setInteger:profile.slot forKey:kCloudActiveKey];
    [self beginLoad];
}

// 在背景讀取目前空間的清單；等候期間可以切換到其他空間
- (void)beginLoad {
    NSNumber *key = @(_active);
    try {
        _loc = LocationFor(_profiles[_active].apiPath);
        _loc.space = _profiles[_active].displayName;
    } catch (const Issue &issue) {
        _connection = IssueText(issue);
        [self enableButtons];
        return;
    }
    _connection = N2L(@"連線中…");
    if (!_tasks[key]) {
        _tasks[key] = NSNull.null;
        Location loc = _loc;
        int sort = _columns.sort;
        bool ascending = _columns.ascending;
        __block id result = nil;
        InBackground(^{
            try { result = ReadListing(loc, sort, ascending); }
            catch (const Issue &issue) { result = IssueText(issue); }
        }, ^{
            if (self->_closed) return;
            self->_tasks[key] = result;
            [self pollLoads];
        });
    }
    [self enableButtons];
}

// 套用讀完的清單：操作進行中先保留，操作結束後再套用；已切換到其他空間的結果直接捨棄
- (void)pollLoads {
    if (_busy || _closed) return;
    for (NSNumber *key in _tasks.allKeys) {
        id result = _tasks[key];
        if (result == NSNull.null) continue;
        [_tasks removeObjectForKey:key];
        if (key.unsignedIntegerValue != _active) continue;
        if ([result isKindOfClass:N2CloudListing.class]) [self applyListing:result selecting:nil];
        else _connection = result;
    }
    [self enableButtons];
}

- (void)applyViewMode {
    _tableScroll.hidden = _icons;
    _iconScroll.hidden = !_icons;
    [_view.itemArray[1] setState:_icons ? NSControlStateValueOff : NSControlStateValueOn];
    [_view.itemArray[2] setState:_icons ? NSControlStateValueOn : NSControlStateValueOff];
}

#pragma mark 資料

- (NSString *)folderPath:(NSString *)folderID { return _folders[folderID].path ?: N2L(@"根目錄"); }

- (N2CloudItem *)itemAtRow:(NSInteger)row {
    return row >= 0 && row < (NSInteger)_visible.count ? _visible[(NSUInteger)row] : nil;
}

- (N2CloudItem *)selected {
    if (_icons) {
        NSIndexPath *p = _collection.selectionIndexPaths.anyObject;
        return p ? [self itemAtRow:p.item] : nil;
    }
    return [self itemAtRow:_table.selectedRow];
}

- (BOOL)emptyFolder:(NSString *)folderID {
    for (N2CloudFolder *f in _folders.allValues) if ([f.parent isEqualToString:folderID]) return NO;
    for (N2CloudItem *r in _rows) if ([r.parent isEqualToString:folderID]) return NO;
    return YES;
}

static NSComparisonResult CompareText(NSString *a, NSString *b) {
    if (!a.length || !b.length) return !a.length ? (!b.length ? NSOrderedSame : NSOrderedAscending) : NSOrderedDescending;
    return [a localizedCaseInsensitiveCompare:b];
}

- (NSString *)typeOf:(N2CloudItem *)item { return item.isFolder ? N2L(@"資料夾") : N2L(@"X60 檔案"); }

// 依目前的搜尋、資料夾與排序重新顯示（只排列已下載的資料，不呼叫伺服器）
- (void)render:(NSString *)selectID {
    if (!selectID) selectID = self.selected.itemID;
    NSString *query = _search.stringValue;
    BOOL all = _searchAll.state == NSControlStateValueOn;
    // 跨資料夾搜尋時一律顯示「路徑」欄（不改變使用者的欄位設定）
    if (!_icons && all != _searchPathVisible) {
        _searchPathVisible = all;
        [_table tableColumnWithIdentifier:@"4"].hidden = !(all || (_columns.visible & pathColumnMask));
    }
    NSMutableArray<N2CloudItem *> *visible = [NSMutableArray array];
    auto matches = [&](NSString *name) {
        return !query.length || [name rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound;
    };
    for (N2CloudFolder *f in _folders.allValues) {
        if ([f.folderID isEqualToString:@"root"]) continue;
        if ((all || [f.parent isEqualToString:_folder]) && matches(f.name)) {
            N2CloudItem *it = [N2CloudItem new];
            it.isFolder = YES; it.itemID = f.folderID; it.name = f.name; it.parent = f.parent;
            [visible addObject:it];
        }
    }
    for (N2CloudItem *r in _rows)
        if ((all || [r.parent isEqualToString:_folder]) && matches(r.name)) [visible addObject:r];
    const int sort = _columns.sort;
    const bool ascending = _columns.ascending;
    [visible sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(N2CloudItem *a, N2CloudItem *b) {
        // 資料夾固定排在檔案前面（與 Windows 檔案總管相同）
        if (a.isFolder != b.isFolder) return a.isFolder ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult order = NSOrderedSame;
        switch (sort) {
            case 1: order = CompareText([self typeOf:a], [self typeOf:b]); break;
            case 2: if (!a.isFolder) order = a.size < b.size ? NSOrderedAscending : a.size > b.size ? NSOrderedDescending : NSOrderedSame; break;
            case 3: if (!a.isFolder) order = a.modified < b.modified ? NSOrderedAscending : a.modified > b.modified ? NSOrderedDescending : NSOrderedSame; break;
            case 4: order = CompareText([self folderPath:a.parent], [self folderPath:b.parent]); break;
            case 5: order = CompareText(a.isFolder ? @"" : @".x60", b.isFolder ? @"" : @".x60"); break;
            default: order = CompareText(a.name, b.name); break;
        }
        if (order != NSOrderedSame) return ascending ? order : (NSComparisonResult)-order;
        NSComparisonResult byName = CompareText(a.name, b.name);
        return byName != NSOrderedSame ? byName : [a.itemID compare:b.itemID];
    }];
    _visible = visible;
    [_table reloadData];
    [_collection reloadData];
    NSInteger restore = -1;
    for (NSUInteger i = 0; i < _visible.count; ++i) if ([_visible[i].itemID isEqualToString:selectID]) restore = (NSInteger)i;
    if (restore >= 0) {
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)restore] byExtendingSelection:NO];
        [_table scrollRowToVisible:restore];
        NSIndexPath *p = [NSIndexPath indexPathForItem:restore inSection:0];
        _collection.selectionIndexPaths = [NSSet setWithObject:p];
        [_collection scrollToItemsAtIndexPaths:[NSSet setWithObject:p] scrollPosition:NSCollectionViewScrollPositionNearestHorizontalEdge];
    } else {
        [_table deselectAll:nil];
        _collection.selectionIndexPaths = [NSSet set];
    }
    [self updateSortIndicator];
    [self enableButtons];
}

- (NSInteger)historyTarget:(NSInteger)step {
    for (NSInteger i = _historyIndex + step; i >= 0 && i < (NSInteger)_history.count; i += step)
        if (![_history[(NSUInteger)i] isEqualToString:_folder] && _folders[_history[(NSUInteger)i]]) return i;
    return -1;
}

- (void)enableButtons {
    N2CloudItem *s = self.selected;
    BOOL loaded = self.isLoaded;
    _open.enabled = loaded && (_save ? _saveName.stringValue.length > 0 : s != nil);
    _newFolder.enabled = _upload.enabled = loaded;
    _refresh.enabled = !self.isLoading;
    _up.enabled = _folders[_folder] && ![_folder isEqualToString:@"root"];
    _back.enabled = [self historyTarget:-1] >= 0;
    _forward.enabled = [self historyTarget:1] >= 0;
    NSString *status = _connection ?: [NSString stringWithFormat:N2L(@"共 %lu 個項目"), (unsigned long)_visible.count];
    if (s) status = [status stringByAppendingFormat:@"  ·  %@%@", s.name, s.isFolder ? @"" : @".x60"];
    _status.stringValue = status;
}

- (void)updateBreadcrumb {
    NSMutableArray<N2CloudFolder *> *chain = [NSMutableArray array];
    for (N2CloudFolder *f = _folders[_folder]; f; f = _folders[f.parent]) {
        [chain insertObject:f atIndex:0];
        if ([f.folderID isEqualToString:@"root"]) break;
    }
    NSMutableArray *items = [NSMutableArray array], *ids = [NSMutableArray array];
    for (N2CloudFolder *f in chain) {
        NSPathControlItem *it = [NSPathControlItem new];
        it.title = [f.folderID isEqualToString:@"root"] ? N2L(@"根目錄") : f.name;
        it.image = [NSImage imageNamed:NSImageNameFolder];
        [items addObject:it];
        [ids addObject:f.folderID ?: @"root"];
    }
    _path.pathItems = items;
    _pathIDs = ids;
}

- (NSImage *)iconFor:(N2CloudItem *)item {
    if (item.isFolder) return [NSImage imageNamed:NSImageNameFolder];
    // 依雲端儲存的語法顯示類型圖示（未指定時用 .x60 圖示）
    NSNumber *key = @(item.syntax);
    NSImage *cached = _syntaxIcons[key];
    if (cached) return cached;
    NSString *ext = @"x60";
    if (item.syntax > 0) {
        NSString *lang = N2LanguageForSyntaxResource(item.syntax, nil);
        static NSDictionary *exts = @{@"text": @"txt", @"c": @"c", @"objc": @"m", @"swift": @"swift", @"java": @"java",
            @"kotlin": @"kt", @"csharp": @"cs", @"js": @"js", @"ts": @"ts", @"json": @"json", @"python": @"py",
            @"php": @"php", @"html": @"html", @"xml": @"xml", @"css": @"css", @"sql": @"sql", @"bash": @"sh",
            @"batch": @"bat", @"ini": @"ini", @"markdown": @"md", @"makefile": @"mk", @"diff": @"diff"};
        if (lang && exts[lang]) ext = exts[lang];
    }
    NSImage *icon = [NSWorkspace.sharedWorkspace iconForFileType:ext];
    _syntaxIcons[key] = icon;
    return icon;
}

static NSString *ModifiedText(uint64_t seconds) {
    if (seconds > 253402300799ull) return @"";
    static NSDateFormatter *f;
    if (!f) {
        f = [NSDateFormatter new];
        f.dateStyle = NSDateFormatterShortStyle;
        f.timeStyle = NSDateFormatterShortStyle;
    }
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)seconds]];
}

- (NSString *)cellText:(N2CloudItem *)item column:(NSInteger)column {
    BOOL all = _searchAll.state == NSControlStateValueOn;
    switch (column) {
        case 0: {
            BOOL pathShown = !_icons && (_searchPathVisible || (_columns.visible & pathColumnMask));
            return all && !pathShown ? [NSString stringWithFormat:@"%@  ·  %@", item.name, [self folderPath:item.parent]] : item.name;
        }
        case 1: return [self typeOf:item];
        case 2: return item.isFolder ? @"" : [NSString stringWithUTF8String:formatFileSize(item.size).c_str()];
        case 3: return item.isFolder ? @"" : ModifiedText(item.modified);
        case 4: return [self folderPath:item.parent];
        case 5: return item.isFolder ? @"" : @".x60";
        default: return @"";
    }
}

#pragma mark 伺服器操作

- (BOOL)guarded:(void (^)(void))work {
    if (_busy || _closed) return NO;
    _busy = YES;
    BOOL ok = YES;
    try {
        work();
    } catch (const Issue &issue) {
        ShowIssue(issue);
        ok = NO;
    }
    _busy = NO;
    [self pollLoads];
    return ok;
}

- (void)refreshSelecting:(NSString *)selectID {
    [self applyListing:ReadListing(_loc, _columns.sort, _columns.ascending) selecting:selectID];
}

- (void)applyListing:(N2CloudListing *)listing selecting:(NSString *)selectID {
    N2CloudFolders *folders = listing.folders;
    // 另存模式第一次讀取：從原檔目前所在的資料夾開始（可能已被搬移）
    if (!_history.count && _save.source && !_save.source.pending && SameBase(_loc.base, _save.source.base))
        for (N2CloudItem *r in listing.rows) if ([r.itemID isEqualToString:_save.source.fileID]) _folder = r.parent;
    if (!selectID) selectID = self.selected.itemID;
    // 目前資料夾被刪除或搬走時，往上找還存在的資料夾
    while (!folders[_folder]) {
        N2CloudFolder *old = _folders[_folder];
        _folder = old && old.parent.length ? old.parent : @"root";
    }
    _rows = listing.rows;
    _folders = folders;
    _connection = nil;
    if (_history.count) _history[(NSUInteger)_historyIndex] = _folder;
    else [_history addObject:_folder];
    [self rebuildTree];
    [self updateBreadcrumb];
    if (_updateTab) {
        for (N2CloudItem *r in _rows) {
            N2CloudFile *info = [N2CloudFile new];
            info.base = _loc.base; info.api = _loc.api; info.space = _loc.space;
            info.fileID = r.itemID; info.name = r.name; info.folder = r.parent;
            info.title = CloudTitle(_loc, r.name, [r.parent isEqualToString:@"root"] ? @"" : _folders[r.parent].path);
            _updateTab(info);
        }
    }
    [self render:selectID];
}

- (void)navigate:(NSString *)folder selecting:(NSString *)selectID { [self navigate:folder selecting:selectID record:YES]; }

- (void)navigate:(NSString *)folder selecting:(NSString *)selectID record:(BOOL)record {
    if (!_folders[folder]) return;
    if (record && _history.count && ![folder isEqualToString:_folder]) {
        [_history removeObjectsInRange:NSMakeRange((NSUInteger)_historyIndex + 1, _history.count - (NSUInteger)_historyIndex - 1)];
        [_history addObject:folder];
        ++_historyIndex;
    }
    _folder = folder;
    _searchAll.state = NSControlStateValueOff;
    _search.stringValue = @"";
    [self updateBreadcrumb];
    [self selectTreeFolder];
    [self render:selectID ?: @""];
}

- (NSData *)downloadItem:(N2CloudItem *)item revision:(NSString **)revision {
    Reply r = Request(_loc, @"download", YES, Form([@"id=" stringByAppendingString:Encode(item.itemID)]), nil, cipherLimit);
    Verify(r);
    if (!ValidRevision(r.revision)) Fail(@"伺服器回應有誤或未完成操作。");
    if (!N2CloudCanSaveX60(r.body)) Fail(@"檔案內容不符合 X60 格式。");
    if (revision) *revision = r.revision;
    return r.body;
}

// 下載到本機：保留原始 X60 密文，不需要解密
- (void)saveDownload:(N2CloudItem *)item {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.title = N2L(@"下載到本地硬碟…");
    p.allowedFileTypes = @[@"x60"];
    p.allowsOtherFileTypes = NO;
    p.extensionHidden = NO;
    p.nameFieldStringValue = [item.name stringByAppendingString:@".x60"];
    if ([p runModal] != NSModalResponseOK || !p.URL) return;
    // 儲存視窗已確認過覆蓋；下載期間才出現的同名檔案要再問一次
    [self writeDownload:item to:p.URL overwrite:[NSFileManager.defaultManager fileExistsAtPath:p.URL.path]];
}

- (void)writeDownload:(N2CloudItem *)item to:(NSURL *)url overwrite:(BOOL)overwrite {
    NSData *bytes = [self downloadItem:item revision:nil];
    NSURL *temp = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:[NSString stringWithFormat:@".n2xs-%@.tmp", NSUUID.UUID.UUIDString]];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![bytes writeToURL:temp options:NSDataWritingWithoutOverwriting error:nil]) {
        [fm removeItemAtURL:temp error:nil];
        Fail(@"無法將下載的檔案儲存到本機。請確認儲存位置及寫入權限。");
    }
    const char *from = temp.fileSystemRepresentation, *to = url.fileSystemRepresentation;
    bool done = overwrite ? rename(from, to) == 0 : renamex_np(from, to, RENAME_EXCL) == 0;
    if (!done && !overwrite && errno == EEXIST) {
        NSAlert *a = [NSAlert new];
        a.alertStyle = NSAlertStyleWarning;
        a.messageText = N2L(@"本機已有同名檔案。要覆蓋嗎？");
        a.informativeText = url.path;
        [a addButtonWithTitle:N2L(@"覆蓋")];
        [a addButtonWithTitle:N2L(@"取消")];
        a.buttons[0].keyEquivalent = @"";
        a.buttons[1].keyEquivalent = @"\r";
        if ([a runModal] != NSAlertFirstButtonReturn) { [fm removeItemAtURL:temp error:nil]; return; }
        done = rename(from, to) == 0;
    } else if (!done && !overwrite && (errno == ENOTSUP || errno == EINVAL)) {
        done = [fm moveItemAtURL:temp toURL:url error:nil];   // 磁碟不支援 RENAME_EXCL：moveItem 遇到同名也會失敗
    }
    if (!done) {
        [fm removeItemAtURL:temp error:nil];
        Fail(@"無法將下載的檔案儲存到本機。請確認儲存位置及寫入權限。");
    }
}

// 新增 EXES 加密檔：開一個空白分頁，第一次儲存時才加密並建立雲端檔案
- (void)createFileIn:(NSString *)folder {
    if (_save) return;
    NSString *name = AskName(N2L(@"新增 EXES 加密檔（.x60）…"), @"", true, true);
    if (!name) return;
    N2CloudFile *f = [N2CloudFile new];
    f.base = _loc.base; f.api = _loc.api; f.space = _loc.space;
    f.fileID = @""; f.name = name; f.folder = folder;
    f.title = CloudTitle(_loc, name, [folder isEqualToString:@"root"] ? @"" : [self folderPath:folder]);
    _opened = f;
    [self finish:NSModalResponseOK];
}

- (void)openItem:(N2CloudItem *)item {
    if (item.isFolder) { [self navigate:item.itemID selecting:@""]; return; }
    if (_save) {   // 另存模式：帶入檔名，再由使用者按「儲存」
        if (![item.parent isEqualToString:_folder]) [self navigate:item.parent selecting:item.itemID];
        _saveName.stringValue = item.name;
        [_panel makeFirstResponder:_saveName];
        return;
    }
    NSString *revision = nil;
    NSData *body = [self downloadItem:item revision:&revision];
    N2CloudFile *f = [N2CloudFile new];
    f.base = _loc.base; f.api = _loc.api; f.space = _loc.space;
    f.fileID = item.itemID; f.name = item.name; f.folder = item.parent;
    f.title = CloudTitle(_loc, item.name, [item.parent isEqualToString:@"root"] ? @"" : [self folderPath:item.parent]);
    f.revision = revision;
    f.payload = body;
    _opened = f;
    [self finish:NSModalResponseOK];
}

- (void)createFolderIn:(NSString *)parent {
    NSString *name = AskName(N2L(@"新增資料夾…"), @"", false);
    if (!name) return;
    NSDictionary *r = JsonResult(Request(_loc, @"folder_create", YES, Form([NSString stringWithFormat:@"parent=%@&name=%@", Encode(parent), Encode(name)])));
    NSDictionary *folder = r[@"folder"];
    if (![folder isKindOfClass:NSDictionary.class]) Fail(@"伺服器回應有誤或未完成操作。");
    NSString *fid = String(folder, @"id");
    if (!ValidId(fid)) Fail(@"伺服器回應有誤或未完成操作。");
    [self refreshSelecting:[parent isEqualToString:_folder] ? fid : parent];
}

- (void)renameItem:(N2CloudItem *)item {
    if (item.isFolder) {
        NSString *name = AskName(N2L(@"更名資料夾…"), item.name, false);
        if (!name || [name isEqualToString:item.name]) return;
        JsonResult(Request(_loc, @"folder_rename", YES, Form([NSString stringWithFormat:@"folder=%@&name=%@", Encode(item.itemID), Encode(name)])));
    } else {
        NSString *name = AskName(N2L(@"更名"), item.name, true);
        if (!name || [name isEqualToString:item.name]) return;
        JsonResult(Request(_loc, @"rename", YES, Form([NSString stringWithFormat:@"id=%@&new_name=%@", Encode(item.itemID), Encode(name)])));
    }
    [self refreshSelecting:item.itemID];
}

- (void)copyItem:(N2CloudItem *)item {
    if (item.isFolder) return;
    NSString *name = AskName(N2L(@"複製一份…"), item.name, true);
    if (!name) return;
    JsonResult(Request(_loc, @"copy", YES, Form([NSString stringWithFormat:@"id=%@&new_name=%@", Encode(item.itemID), Encode(name)])));
    [self refreshSelecting:item.itemID];
}

- (void)moveItem:(N2CloudItem *)item {
    if (item.isFolder) {
        NSString *destination = item.parent;
        while (PickFolder(N2L(@"搬移資料夾到…"), _folders, &destination, item.itemID)) {
            if ([destination isEqualToString:item.parent]) return;
            try {
                Reply r = Request(_loc, @"folder_move", YES, Form([NSString stringWithFormat:@"folder=%@&destination=%@", Encode(item.itemID), Encode(destination)]));
                if (r.status == 400) {
                    id o = [NSJSONSerialization JSONObjectWithData:r.body options:0 error:nil];
                    if ([o isKindOfClass:NSDictionary.class] && [o[@"error"] isEqual:@"invalid_function"]) Fail(@"請更新伺服器上的 Notepad2XS 雲端 PHP。");
                }
                JsonResult(r);
            } catch (const Issue &issue) {
                if (issue.status != 409 || ![issue.text isEqualToString:N2L(@"這個位置已有同名資料夾。")]) throw;
                N2CloudMessage(nil, N2L(@"目的地已有同名資料夾。請選其他位置，或先重新命名。"));
                continue;
            }
            [self refreshSelecting:item.itemID];
            return;
        }
        return;
    }
    Destination target;
    target.folder = item.parent;
    target.name = item.name;
    while (ChooseDestination(N2L(@"搬移檔案…"), _folders, target)) {
        if ([target.folder isEqualToString:item.parent] && [target.name isEqualToString:item.name]) return;
        try {
            NSDictionary *r = JsonResult(Request(_loc, @"move", YES, Form([NSString stringWithFormat:@"id=%@&destination=%@&new_name=%@",
                Encode(item.itemID), Encode(target.folder), Encode(target.name)])));
            if (_updateTab) _updateTab(MetadataFile(_loc, r));
        } catch (const Issue &issue) {
            if (issue.status != 409 || ![issue.text isEqualToString:N2L(@"雲端已有同名檔案。")]) throw;
            N2CloudMessage(nil, N2L(@"目的地已有同名檔案。請改名或選擇其他資料夾。"));
            continue;
        }
        [self refreshSelecting:item.itemID];
        return;
    }
}

- (void)deleteItem:(N2CloudItem *)item {
    if (item.isFolder) {
        if (![self emptyFolder:item.itemID]) { N2CloudMessage(nil, N2L(@"請先移出這個資料夾中的檔案與子資料夾。")); return; }
        if (!ConfirmDelete(N2L(@"刪除資料夾…"), N2L(@"確定要刪除這個資料夾嗎？"), [self folderPath:item.itemID])) return;
        JsonResult(Request(_loc, @"folder_delete", YES, Form([@"folder=" stringByAppendingString:Encode(item.itemID)])));
    } else {
        if (!ConfirmDelete(N2L(@"刪除"), N2L(@"要刪除這份雲端檔案嗎？"), [item.name stringByAppendingString:@".x60"])) return;
        JsonResult(Request(_loc, @"delete", YES, Form([@"id=" stringByAppendingString:Encode(item.itemID)])));
    }
    [self refreshSelecting:item.itemID];
}

- (void)showProperties:(N2CloudItem *)item {
    NSString *text = [NSString stringWithFormat:@"%@: %@\n%@: %@", N2L(@"檔名"), item.name, N2L(@"資料夾"), [self folderPath:item.parent]];
    if (!item.isFolder)
        text = [text stringByAppendingFormat:@"\n%@: %@\n%@: %@\n%@: %llu B", N2L(@"伺服器"), _loc.base, N2L(@"最後修改時間"), ModifiedText(item.modified), N2L(@"大小"), item.size];
    ShowText(N2L(@"屬性"), text);
}

- (void)uploadLocal {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.allowedFileTypes = @[@"x60"];
    p.allowsMultipleSelection = NO;
    if ([p runModal] != NSModalResponseOK || !p.URL) return;
    NSURL *url = p.URL;
    if (!HasX60Extension(url.lastPathComponent)) Fail(@"檔案內容不符合 X60 格式。");
    NSData *bytes = ReadX60(url);
    Destination target;
    target.folder = _folder;
    target.name = url.lastPathComponent.stringByDeletingPathExtension;
    while (ChooseDestination(N2L(@"上傳"), _folders, target)) {
        N2CloudFile *saved = nil;
        SaveOutcome outcome = SaveNewTarget(N2L(@"上傳"), _loc, target, bytes, &saved);
        if (outcome == SaveOutcome::Retry) continue;
        if (outcome == SaveOutcome::Saved) [self refreshSelecting:saved.fileID];
        return;
    }
}

// 拖曳上傳單一檔案：同名時可「更名／覆蓋／跳過」；回傳上傳後的檔名（跳過回傳 nil）
- (NSString *)uploadDroppedFile:(NSURL *)url folder:(NSString *)folder {
    NSString *leaf = url.lastPathComponent;
    if (!HasX60Extension(leaf)) Fail(@"檔案內容不符合 X60 格式。");
    NSData *bytes = ReadX60(url);
    NSString *name = leaf.stringByDeletingPathExtension;
    if (!ValidName(name)) name = AskName(N2L(@"上傳"), @"", true);
    while (name.length) {
        NSString *query = NamedQuery(folder, name);
        try {
            N2CloudFile *saved = MetadataFile(_loc, Upload(_loc, query, nil, bytes));
            return [saved.name stringByAppendingString:@".x60"];
        } catch (const Issue &issue) {
            if (issue.status != 409 || ![issue.text isEqualToString:N2L(@"雲端已有同名檔案。")]) throw;
        }
        N2CloudFile *current = MetadataFile(_loc, JsonResult(Request(_loc, [@"stat&" stringByAppendingString:query])));
        N2CloudForm *f = [N2CloudForm formWithTitle:N2L(@"上傳")];
        [f addText:[NSString stringWithFormat:@"%@\n\n%@", N2L(@"目的地已有同名檔案。請選擇如何處理。"), current.title]];
        [f addButton:N2L(@"跳過") code:3 key:@"\r"];
        [f addButton:N2L(@"覆蓋") code:2 key:nil];
        [f addButton:N2L(@"更名") code:1 key:nil];
        NSInteger action = [f run];
        if (action == 1) { name = AskName(N2L(@"更名"), name, true); continue; }
        if (action != 2) return nil;
        N2CloudFile *saved = MetadataFile(_loc, Upload(_loc, query, current.revision, bytes));
        if (![saved.fileID isEqualToString:current.fileID]) Fail(@"伺服器回應有誤或未完成操作。");
        return [saved.name stringByAppendingString:@".x60"];
    }
    return nil;
}

- (void)uploadDropped:(NSArray<NSURL *> *)urls toFolder:(NSString *)folder {
    if (_busy || _save || !self.isLoaded || !urls.count) return;
    _busy = YES;
    NSString *destination = folder ?: _folder;
    if (_searchAll.state == NSControlStateValueOn &&
        !PickFolder(N2L(@"確認上傳位置"), _folders, &destination, nil)) { _busy = NO; [self pollLoads]; return; }
    NSMutableString *detail = [NSMutableString stringWithFormat:@"%@  %@\n\n", N2L(@"資料夾"), [self folderPath:destination]];
    NSUInteger uploaded = 0, failed = 0, skipped = 0;
    for (NSURL *url in urls) {
        try {
            NSString *saved = [self uploadDroppedFile:url folder:destination];
            if (saved) { ++uploaded; [detail appendFormat:@"%@  %@\n", N2L(@"已上傳"), saved]; }
            else { ++skipped; [detail appendFormat:@"%@  %@\n", N2L(@"已跳過"), url.lastPathComponent]; }
        } catch (const Issue &issue) {
            ++failed;
            [detail appendFormat:@"%@  %@  ·  %@\n", N2L(@"失敗"), url.lastPathComponent, issue.text];
        }
    }
    if (uploaded) {
        try { [self refreshSelecting:nil]; } catch (const Issue &issue) { ShowIssue(issue); }
    }
    _busy = NO;
    NSString *counts = [NSString stringWithFormat:@"%@ %lu     %@ %lu     %@ %lu", N2L(@"已上傳"), (unsigned long)uploaded,
                        N2L(@"失敗"), (unsigned long)failed, N2L(@"已跳過"), (unsigned long)skipped];
    ShowText(N2L(@"上傳結果"), [NSString stringWithFormat:@"%@\n\n%@", counts, detail]);
    [self pollLoads];
}

#pragma mark 按鈕與選單

- (void)perform:(void (^)(N2CloudItem *item))action needsItem:(BOOL)needsItem {
    N2CloudItem *item = self.selected;
    if ((needsItem && !item) || !self.isLoaded) return;
    [self guarded:^{ action(item); }];
}

- (void)openSelected { [self perform:^(N2CloudItem *it) { [self openItem:it]; } needsItem:YES]; }
- (IBAction)openPressed:(id)sender { [self openSelected]; }
- (IBAction)tableDoubleClick:(id)sender { if (_table.clickedRow >= 0) [self openSelected]; }
- (IBAction)renamePressed:(id)sender { if (!_save) [self perform:^(N2CloudItem *it) { [self renameItem:it]; } needsItem:YES]; }
- (IBAction)copyPressed:(id)sender { if (!_save) [self perform:^(N2CloudItem *it) { [self copyItem:it]; } needsItem:YES]; }
- (IBAction)movePressed:(id)sender { if (!_save) [self perform:^(N2CloudItem *it) { [self moveItem:it]; } needsItem:YES]; }
- (IBAction)deletePressed:(id)sender { if (!_save) [self perform:^(N2CloudItem *it) { [self deleteItem:it]; } needsItem:YES]; }
- (IBAction)propertiesPressed:(id)sender { [self perform:^(N2CloudItem *it) { [self showProperties:it]; } needsItem:YES]; }
- (IBAction)downloadPressed:(id)sender { if (!_save) [self perform:^(N2CloudItem *it) { if (!it.isFolder) [self saveDownload:it]; } needsItem:YES]; }
- (IBAction)newFilePressed:(id)sender { if (self.isLoaded) [self guarded:^{ [self createFileIn:self->_folder]; }]; }
- (IBAction)newFilePressedInFolder:(id)sender { [self perform:^(N2CloudItem *it) { if (it.isFolder) [self createFileIn:it.itemID]; } needsItem:YES]; }
- (IBAction)newFolderPressed:(id)sender { if (self.isLoaded) [self guarded:^{ [self createFolderIn:self->_folder]; }]; }
- (IBAction)newChildFolderPressed:(id)sender {
    [self perform:^(N2CloudItem *it) { if (it.isFolder) [self createFolderIn:it.itemID]; } needsItem:YES];
}
- (IBAction)uploadPressed:(id)sender { if (self.isLoaded && !_save) [self guarded:^{ [self uploadLocal]; }]; }
- (IBAction)refreshPressed:(id)sender { if (!_busy && !self.isLoading) [self beginLoad]; }
- (IBAction)openLocationPressed:(id)sender {
    N2CloudItem *it = self.selected;
    if (it) [self navigate:it.parent selecting:it.itemID];
}
- (IBAction)goUp:(id)sender {
    if (_busy || !_folders[_folder] || [_folder isEqualToString:@"root"]) return;
    NSString *child = _folder;
    [self navigate:_folders[_folder].parent ?: @"root" selecting:child];
}
- (void)goHistory:(NSInteger)step {
    NSInteger target = _busy ? -1 : [self historyTarget:step];
    if (target < 0) return;
    _historyIndex = target;
    [self navigate:_history[(NSUInteger)target] selecting:@"" record:NO];
}
- (IBAction)goBack:(id)sender { [self goHistory:-1]; }
- (IBAction)goForward:(id)sender { [self goHistory:1]; }

// 關閉視窗：保存欄位、樹的寬度與顯示狀態（視窗大小由系統保存）；另存成功時記住目的資料夾
- (void)finish:(NSModalResponse)code {
    if (_closed) return;
    _closed = YES;
    if (code == NSModalResponseOK && _save) RememberSaveFolder(_profiles[_active], _opened.folder);
    [self saveColumns];
    if (_treeVisible) _treeWidth = NSWidth(_treeScroll.frame);
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setDouble:_treeWidth forKey:kCloudTreeWidthKey];
    [d setBool:_treeVisible forKey:kCloudTreeVisibleKey];
    EndModal(code);
}
- (IBAction)closePressed:(id)sender { if (!_busy) [self finish:NSModalResponseCancel]; }
- (BOOL)windowShouldClose:(NSWindow *)w { [self closePressed:nil]; return NO; }

#pragma mark 另存到雲端

- (IBAction)savePressed:(id)sender {
    if (!_save || _busy || !self.isLoaded) return;
    __block NSString *query = nil, *revision = nil, *expected = nil;
    __block BOOL go = NO, cancelled = NO;
    [self guarded:^{
        NSString *name = WithoutX60(self->_saveName.stringValue);
        if (!ValidName(name)) Fail(@"請輸入有效檔名並省略 .x60 副檔名。");
        query = NamedQuery(self->_folder, name);
        Reply reply = Request(self->_loc, [@"stat&" stringByAppendingString:query]);
        if (reply.status == 404) {
            try { Verify(reply); }
            catch (const Issue &issue) { if (![issue.text isEqualToString:N2L(@"找不到指定的雲端檔案或 API。")]) throw; }
            go = YES;
            return;
        }
        N2CloudFile *existing = MetadataFile(self->_loc, JsonResult(reply));
        if (self->_save.isOpen && self->_save.isOpen(existing)) Fail(@"這個檔案已在另一個分頁開啟。請選擇其他檔名。");
        N2CloudForm *f = [N2CloudForm formWithTitle:self->_panel.title];
        [f addText:[NSString stringWithFormat:@"%@\n\n%@ / %@.x60", N2L(@"要覆蓋這份雲端檔案嗎？"), [self folderPath:self->_folder], existing.name]];
        [f addButton:N2L(@"取消") code:NSModalResponseCancel key:@"\e"];
        [f addButton:N2L(@"改名或換位置") code:1 key:@"\r"];
        [f addButton:N2L(@"覆蓋") code:2 key:nil];
        NSInteger action = [f run];
        if (action == 2) { revision = existing.revision; expected = existing.fileID; go = YES; }
        else if (action == 1) [self->_panel makeFirstResponder:self->_saveName];
        else cancelled = YES;
    }];
    if (cancelled) { [self finish:NSModalResponseCancel]; return; }
    if (!go) return;
    _busy = YES;   // 加密與上傳期間不接受其他操作
    _save.makeCipher(_panel, ^(NSData *cipher) {
        BOOL saved = NO;
        if (cipher) {
            try {
                if (self->_save.unchanged && !self->_save.unchanged()) Fail(@"雲端儲存未完成，請確認後重試。");
                N2CloudFile *file = MetadataFile(self->_loc, Upload(self->_loc, query, revision, cipher));
                if (expected && ![file.fileID isEqualToString:expected]) Fail(@"伺服器回應有誤或未完成操作。");
                self->_opened = file;
                saved = YES;
            } catch (const Issue &issue) { ShowIssue(issue); }
        }
        self->_busy = NO;
        if (saved) [self finish:NSModalResponseOK];
        else [self pollLoads];
    });
}

- (IBAction)pathClicked:(id)sender {
    NSPathControlItem *clicked = _path.clickedPathItem;
    NSUInteger i = clicked ? [_path.pathItems indexOfObject:clicked] : NSNotFound;
    if (i != NSNotFound && i < _pathIDs.count && !_busy) [self navigate:_pathIDs[i] selecting:@""];
}
- (IBAction)searchChanged:(id)sender { if (!_busy) [self render:nil]; }
- (void)controlTextDidChange:(NSNotification *)n {
    if (n.object == _search && !_busy) [self render:nil];
    else if (n.object == _saveName) [self enableButtons];
}

- (void)setIcons:(BOOL)icons {
    if (icons == _icons) return;
    NSString *selected = self.selected.itemID;
    _icons = icons;
    [self applyViewMode];
    [NSUserDefaults.standardUserDefaults setObject:icons ? @"Icons" : @"Details" forKey:kCloudViewKey];
    [self render:selected];
    [_panel makeFirstResponder:icons ? (NSView *)_collection : (NSView *)_table];
}
- (IBAction)showDetails:(id)sender { [self setIcons:NO]; }
- (IBAction)showIcons:(id)sender { [self setIcons:YES]; }

- (IBAction)sortPressed:(NSMenuItem *)sender {
    if (sender.tag >= 100) _columns.ascending = sender.tag == 100;
    else if (sender.tag != _columns.sort) { _columns.sort = (int)sender.tag; _columns.ascending = sender.tag != 2 && sender.tag != 3; }
    [self saveSort];
    [self render:nil];
}

- (NSMenuItem *)item:(NSMenu *)m title:(NSString *)zh action:(SEL)action key:(NSString *)key enabled:(BOOL)enabled {
    NSMenuItem *it = [m addItemWithTitle:N2L(zh) action:action keyEquivalent:key ?: @""];
    if (key.length) it.keyEquivalentModifierMask = 0;
    it.target = self;
    it.enabled = enabled;
    return it;
}

- (NSMenu *)menuForItem:(N2CloudItem *)item {
    if (_busy || !self.isLoaded) return nil;
    NSMenu *m = [NSMenu new];
    m.autoenablesItems = NO;
    if (item) {
        if (!_save || item.isFolder) [self item:m title:@"開啟" action:@selector(openPressed:) key:nil enabled:YES];
        if (!_save && !item.isFolder) [self item:m title:@"下載到本地硬碟…" action:@selector(downloadPressed:) key:nil enabled:YES];
        if (_searchAll.state == NSControlStateValueOn) [self item:m title:@"開啟所在資料夾" action:@selector(openLocationPressed:) key:nil enabled:YES];
        if (item.isFolder) {
            [m addItem:NSMenuItem.separatorItem];
            [self item:m title:@"新增子資料夾…" action:@selector(newChildFolderPressed:) key:nil enabled:YES];
            if (!_save) [self item:m title:@"新增 EXES 加密檔（.x60）…" action:@selector(newFilePressedInFolder:) key:nil enabled:YES];
        } else if (!_save) {
            [m addItem:NSMenuItem.separatorItem];
            [self item:m title:@"複製一份…" action:@selector(copyPressed:) key:nil enabled:YES];
        }
        if (!_save) {
            [self item:m title:@"搬移到…" action:@selector(movePressed:) key:nil enabled:YES];
            NSString *f2 = [NSString stringWithFormat:@"%C", (unichar)NSF2FunctionKey];
            [self item:m title:item.isFolder ? @"更名資料夾…" : @"更名" action:@selector(renamePressed:) key:f2 enabled:YES];
            [m addItem:NSMenuItem.separatorItem];
            [self item:m title:item.isFolder ? @"刪除資料夾…" : @"刪除" action:@selector(deletePressed:) key:nil
               enabled:!item.isFolder || [self emptyFolder:item.itemID]];
        }
        if (m.numberOfItems) [m addItem:NSMenuItem.separatorItem];
        [self item:m title:@"屬性" action:@selector(propertiesPressed:) key:nil enabled:YES];
    } else {
        [self item:m title:@"新增資料夾…" action:@selector(newFolderPressed:) key:nil enabled:YES];
        if (!_save) [self item:m title:@"新增 EXES 加密檔（.x60）…" action:@selector(newFilePressed:) key:nil enabled:YES];
        NSString *f5 = [NSString stringWithFormat:@"%C", (unichar)NSF5FunctionKey];
        [self item:m title:@"重新整理" action:@selector(refreshPressed:) key:f5 enabled:YES];
        NSMenuItem *sortItem = [m addItemWithTitle:N2L(@"排序方式") action:nil keyEquivalent:@""];
        NSMenu *sort = [NSMenu new];
        sort.autoenablesItems = NO;
        for (NSInteger i = 0; i < (NSInteger)columnCount; ++i) {
            NSMenuItem *it = [sort addItemWithTitle:ColumnTitle(i) action:@selector(sortPressed:) keyEquivalent:@""];
            it.target = self; it.tag = i;
            it.state = i == _columns.sort ? NSControlStateValueOn : NSControlStateValueOff;
        }
        [sort addItem:NSMenuItem.separatorItem];
        for (NSInteger dir = 0; dir < 2; ++dir) {
            NSMenuItem *it = [sort addItemWithTitle:N2L(dir == 0 ? @"遞增" : @"遞減") action:@selector(sortPressed:) keyEquivalent:@""];
            it.target = self; it.tag = 100 + dir;
            it.state = (dir == 0) == _columns.ascending ? NSControlStateValueOn : NSControlStateValueOff;
        }
        sortItem.submenu = sort;
    }
    return m;
}

// 資料夾樹的右鍵選單（R172）。選單開著時清單可能更新，所以只記住空間編號與資料夾 ID
- (NSMenu *)menuForNode:(N2CloudNode *)node {
    if (_busy || _navigating || !node) return nil;
    BOOL root = node.isRoot, current = node.profile == _active && self.isLoaded;
    if (!root && !current) return nil;
    NSMenu *m = [NSMenu new];
    m.autoenablesItems = NO;
    NSArray *target = @[@(node.profile), node.folderID];
    auto add = [&](NSString *zh, NSInteger tag, BOOL enabled) {
        NSMenuItem *it = [self item:m title:zh action:@selector(treeAction:) key:nil enabled:enabled];
        it.tag = tag;
        it.representedObject = target;
    };
    add(@"開啟", 0, YES);
    [m addItem:NSMenuItem.separatorItem];
    add(@"新增子資料夾…", 1, current);
    if (!_save) {
        add(@"新增 EXES 加密檔（.x60）…", 2, current);
        if (!root) {
            add(@"搬移到…", 3, YES);
            add(@"更名資料夾…", 4, YES);
            [m addItem:NSMenuItem.separatorItem];
            add(@"刪除資料夾…", 5, [self emptyFolder:node.folderID]);
        }
    }
    [m addItem:NSMenuItem.separatorItem];
    add(@"屬性", 6, YES);
    return m;
}

- (IBAction)treeAction:(NSMenuItem *)sender {
    NSUInteger profile = [sender.representedObject[0] unsignedIntegerValue];
    NSString *folderID = sender.representedObject[1];
    BOOL root = [folderID isEqualToString:@"root"];
    if (_busy || profile >= _profiles.count) return;
    if (root && sender.tag == 0) {
        if (profile != _active) [self selectProfile:profile remember:YES];
        else if (!_folders.count && !self.isLoading) [self beginLoad];
        else [self navigate:folderID selecting:@""];
        return;
    }
    if (root && sender.tag == 6) {
        [self guarded:^{
            N2CloudProfile *p = self->_profiles[profile];
            ShowText(N2L(@"屬性"), [NSString stringWithFormat:@"%@: %@\n%@: %@\n%@: %@", N2L(@"檔名"), p.displayName,
                                    N2L(@"資料夾"), N2L(@"根目錄"), N2L(@"伺服器"), LocationFor(p.apiPath).base]);
        }];
        return;
    }
    N2CloudFolder *f = profile == _active && self.isLoaded ? _folders[folderID] : nil;
    if (!f) return;
    N2CloudItem *it = [N2CloudItem new];
    it.isFolder = YES; it.itemID = f.folderID; it.name = f.name; it.parent = f.parent;
    [self guarded:^{
        switch (sender.tag) {
            case 0: [self navigate:it.itemID selecting:@""]; break;
            case 1: [self createFolderIn:it.itemID]; break;
            case 2: [self createFileIn:it.itemID]; break;
            case 3: if (!self->_save) [self moveItem:it]; break;
            case 4: if (!self->_save) [self renameItem:it]; break;
            case 5: if (!self->_save) [self deleteItem:it]; break;
            case 6: [self showProperties:it]; break;
        }
    }];
}

- (BOOL)handleNavigationKey:(NSEvent *)e {
    if (_busy) return YES;
    NSString *ch = e.charactersIgnoringModifiers;
    unichar c = ch.length ? [ch characterAtIndex:0] : 0;
    NSEventModifierFlags mods = e.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagCommand);
    if (c == NSF5FunctionKey) { [self refreshPressed:nil]; return YES; }
    if (!mods) return NO;
    if (c == NSUpArrowFunctionKey) { [self goUp:nil]; return YES; }
    if (c == NSLeftArrowFunctionKey) { [self goBack:nil]; return YES; }
    if (c == NSRightArrowFunctionKey) { [self goForward:nil]; return YES; }
    return NO;
}

- (BOOL)handleKey:(NSEvent *)e {
    if ([self handleNavigationKey:e]) return YES;
    NSString *ch = e.charactersIgnoringModifiers;
    unichar c = ch.length ? [ch characterAtIndex:0] : 0;
    if (c == NSF2FunctionKey) { [self renamePressed:nil]; return YES; }
    if ((c == NSDeleteCharacter || c == NSDeleteFunctionKey || c == NSBackspaceCharacter) && self.selected) { [self deletePressed:nil]; return YES; }
    if ((c == '\r' || c == 3) && self.selected) { [self openSelected]; return YES; }
    return NO;
}

#pragma mark 欄位（顯示／隱藏、順序、寬度、排序）

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != _table.headerView.menu) return;
    [menu removeAllItems];
    [menu addItemWithTitle:N2L(@"欄位") action:nil keyEquivalent:@""].enabled = NO;
    [menu addItem:NSMenuItem.separatorItem];
    for (NSInteger i = 0; i < (NSInteger)columnCount; ++i) {
        NSMenuItem *it = [menu addItemWithTitle:ColumnTitle(i) action:i ? @selector(toggleColumn:) : nil keyEquivalent:@""];
        it.target = self;
        it.tag = i;
        it.state = (_columns.visible & (1u << i)) || (i == 4 && _searchPathVisible) ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(toggleColumn:)) return item.tag != 0 && !(item.tag == 4 && _searchPathVisible);   // 名稱欄固定顯示；跨資料夾搜尋時路徑欄固定顯示
    return YES;
}

- (IBAction)toggleColumn:(NSMenuItem *)sender {
    if (sender.tag <= 0 || sender.tag >= (NSInteger)columnCount || (sender.tag == 4 && _searchPathVisible)) return;
    NSTableColumn *c = [_table tableColumnWithIdentifier:[NSString stringWithFormat:@"%ld", (long)sender.tag]];
    c.hidden = !c.hidden;
    [self saveColumns];
    [self render:nil];   // 「搜尋所有資料夾」時，路徑欄隱藏後改在名稱後顯示位置
}

- (void)columnsChanged:(NSNotification *)n { if (_panel.isVisible) [self saveColumns]; }

- (void)saveColumns {
    unsigned visible = 1u;
    std::array<int, columnCount> order{};
    size_t i = 0;
    for (NSTableColumn *c in _table.tableColumns) {
        const int index = c.identifier.intValue;
        if (i < columnCount) order[i++] = index;
        // 跨資料夾搜尋暫時顯示的路徑欄不算使用者的設定
        if (index == 4 && _searchPathVisible ? (_columns.visible & pathColumnMask) != 0 : !c.hidden) visible |= 1u << index;
        _columns.widths[(size_t)index] = std::clamp((int)lround(c.width), 32, 1200);
    }
    if (i == columnCount) _columns.order = order;
    _columns.visible = visible;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setInteger:_columns.visible forKey:kCloudColumnsVisibleKey];
    [d setObject:[NSString stringWithUTF8String:integerList(_columns.order).c_str()] forKey:kCloudColumnsOrderKey];
    [d setObject:[NSString stringWithUTF8String:integerList(_columns.widths).c_str()] forKey:kCloudColumnsWidthsKey];
}

- (void)saveSort {
    [NSUserDefaults.standardUserDefaults setInteger:_columns.sort forKey:kCloudSortKey];
    [NSUserDefaults.standardUserDefaults setBool:_columns.ascending forKey:kCloudSortAscendingKey];
}

- (void)updateSortIndicator {
    for (NSTableColumn *c in _table.tableColumns) {
        NSImage *image = nil;
        if (c.identifier.intValue == _columns.sort)
            image = [NSImage imageNamed:_columns.ascending ? @"NSAscendingSortIndicator" : @"NSDescendingSortIndicator"];
        [_table setIndicatorImage:image inTableColumn:c];
    }
}

- (void)tableView:(NSTableView *)t didClickTableColumn:(NSTableColumn *)c {
    if (_busy) return;
    clickSort(_columns, c.identifier.intValue);
    [self saveSort];
    [self render:nil];
}

#pragma mark 表格資料

- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return (NSInteger)_visible.count; }

- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    N2CloudItem *it = [self itemAtRow:row];
    return it ? [self cellText:it column:c.identifier.integerValue] : @"";
}

- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    NSInteger column = c.identifier.integerValue;
    NSString *ident = column == 0 ? @"name" : @"text";
    NSTableCellView *cell = [t makeViewWithIdentifier:ident owner:self] ?: (column == 0 ? IconCell(ident) : TextCell(ident));
    N2CloudItem *it = [self itemAtRow:row];
    cell.textField.stringValue = it ? [self cellText:it column:column] : @"";
    cell.textField.alignment = column == 2 ? NSTextAlignmentRight : NSTextAlignmentLeft;
    if (column == 0) cell.imageView.image = it ? [self iconFor:it] : nil;
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)n { [self enableButtons]; }

- (NSDragOperation)validateDropFor:(NSArray<NSURL *> *)urls {
    return !_busy && !_save && self.isLoaded && urls.count ? NSDragOperationCopy : NSDragOperationNone;
}

static NSArray<NSURL *> *DroppedURLs(id<NSDraggingInfo> info) {
    return [info.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}] ?: @[];
}

- (NSDragOperation)tableView:(NSTableView *)t validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)op {
    N2CloudItem *it = [self itemAtRow:row];
    if (!(it && it.isFolder && op == NSTableViewDropOn)) [t setDropRow:-1 dropOperation:NSTableViewDropOn];
    return [self validateDropFor:DroppedURLs(info)];
}

- (BOOL)tableView:(NSTableView *)t acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)op {
    N2CloudItem *it = op == NSTableViewDropOn ? [self itemAtRow:row] : nil;
    NSArray *urls = DroppedURLs(info);
    NSString *folder = it.isFolder ? it.itemID : nil;
    // 拖放結束後再處理（拖放期間不要開啟對話框）
    dispatch_async(dispatch_get_main_queue(), ^{ [self uploadDropped:urls toFolder:folder]; });
    return urls.count > 0;
}

#pragma mark 圖示資料

- (NSInteger)collectionView:(NSCollectionView *)cv numberOfItemsInSection:(NSInteger)section { return (NSInteger)_visible.count; }

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)cv itemForRepresentedObjectAtIndexPath:(NSIndexPath *)p {
    N2CloudIconItem *item = [cv makeItemWithIdentifier:@"icon" forIndexPath:p];
    N2CloudItem *it = [self itemAtRow:p.item];
    item.textField.stringValue = it ? [self cellText:it column:0] : @"";
    item.imageView.image = it ? [self iconFor:it] : nil;
    item.selected = [cv.selectionIndexPaths containsObject:p];
    return item;
}

- (void)collectionView:(NSCollectionView *)cv didSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths { [self enableButtons]; }
- (void)collectionView:(NSCollectionView *)cv didDeselectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths { [self enableButtons]; }

- (NSDragOperation)collectionView:(NSCollectionView *)cv validateDrop:(id<NSDraggingInfo>)info
                proposedIndexPath:(NSIndexPath **)path dropOperation:(NSCollectionViewDropOperation *)op {
    N2CloudItem *it = path && *path ? [self itemAtRow:(*path).item] : nil;
    if (!(it.isFolder && *op == NSCollectionViewDropOn)) *op = NSCollectionViewDropBefore;
    return [self validateDropFor:DroppedURLs(info)];
}

- (BOOL)collectionView:(NSCollectionView *)cv acceptDrop:(id<NSDraggingInfo>)info indexPath:(NSIndexPath *)path
         dropOperation:(NSCollectionViewDropOperation)op {
    N2CloudItem *it = op == NSCollectionViewDropOn ? [self itemAtRow:path.item] : nil;
    NSArray *urls = DroppedURLs(info);
    NSString *folder = it.isFolder ? it.itemID : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ [self uploadDropped:urls toFolder:folder]; });
    return urls.count > 0;
}

#pragma mark 執行

- (N2CloudFile *)run {
    [_panel center];
    [self selectProfile:_active remember:NO];   // 清單在背景讀取，視窗先出現
    if (_save) [_panel makeFirstResponder:_saveName];
    else [_panel makeFirstResponder:_icons ? (NSView *)_collection : (NSView *)_table];
    [self applyTreeVisibility];
    [NSApp runModalForWindow:_panel];
    _closed = YES;
    [_panel orderOut:nil];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    return _opened;
}
@end

static N2CloudFile *RunBrowser(void (^updateTab)(N2CloudFile *), N2CloudSaveRequest *save) {
    ModalGuard guard;   // 視窗開著時 F10 等快速鍵仍會送到 App：不可再開第二個
    if (!guard.entered) return nil;
    try {
        NSMutableArray<N2CloudProfile *> *profiles = ReadProfiles();
        NSUInteger active = ActiveProfileIndex(profiles);
        // 另存雲端分頁：從原檔所在的空間開始；設定已移除時暫時加入「原始空間」
        if (save.source && !(profiles.count && SameBase(profiles[active].apiPath, save.source.base))) {
            active = NSNotFound;
            for (NSUInteger i = 0; i < profiles.count && active == NSNotFound; ++i)
                if (SameBase(profiles[i].apiPath, save.source.base)) active = i;
            if (active == NSNotFound) {
                N2CloudProfile *p = [N2CloudProfile new];
                p.apiPath = save.source.base;
                p.name = [NSString stringWithFormat:@"%@ · %@", N2L(@"原始空間"), save.source.base];
                active = profiles.count;
                [profiles addObject:p];
            }
        }
        if (!profiles.count) Fail(@"請先在「雲端設定」填寫 API 路徑。");
        N2CloudBrowser *b = [[N2CloudBrowser alloc] initWithProfiles:profiles active:active save:save];
        b->_updateTab = updateTab;
        return [b run];
    } catch (const Issue &issue) {
        ShowIssue(issue);
    }
    return nil;
}

N2CloudFile *N2CloudBrowse(NSWindow *parent, void (^updateTab)(N2CloudFile *)) { return RunBrowser(updateTab, nil); }
N2CloudFile *N2CloudSaveAs(NSWindow *parent, N2CloudSaveRequest *request) { return RunBrowser(nil, request); }
