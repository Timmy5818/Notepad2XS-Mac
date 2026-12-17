// 插入 → 系統資訊（對應 Windows 版 R124 MIS 工具）與 工具 → 外部工具 → 開始（R127、R172）
// 以 macOS 內建指令取得對應資訊；在背景執行、可取消，結果一次插入啟動時的游標位置（一次復原）
#import "EditorExtras.h"
#import "DesktopGrayscale.h"
#import "Document.h"
#import "Localization.h"
#import "N2Common.h"
#import <Cocoa/Cocoa.h>
#include <signal.h>
#include <string>
#include <vector>
#include <atomic>
#include <memory>

namespace {
const NSUInteger kOutputLimit = 1024 * 1024;      // 單項輸出上限
const NSUInteger kReportLimit = 600000;           // 整份報告字元上限
const NSTimeInterval kCommandTimeout = 120, kTotalTimeout = 300;

struct Query {
    NSString *title;
    NSArray<NSString *> *command;   // 完整路徑＋參數；不經過 shell
    BOOL inReport, defaultOn;
};

NSArray<NSString *> *EventCommand(NSInteger count) {
    // count 已限制在 1～200，只有數字會進入指令
    return @[@"/bin/zsh", @"-c", [NSString stringWithFormat:
        @"/usr/bin/log show --last 1d --style compact --predicate 'messageType == error OR messageType == fault' 2>/dev/null | /usr/bin/tail -n %ld", (long)count]];
}

const std::vector<Query> &Queries() {
    static const std::vector<Query> q = {
        {@"網路卡資訊", @[@"/sbin/ifconfig", @"-a"], YES, YES},
        {@"網路聆聽資訊", @[@"/usr/sbin/lsof", @"-nP", @"-iTCP", @"-sTCP:LISTEN", @"-iUDP"], YES, NO},
        {@"DNS 設定", @[@"/usr/sbin/scutil", @"--dns"], YES, NO},
        {@"路由表", @[@"/usr/sbin/netstat", @"-rn"], YES, YES},
        {@"路由追蹤測試（8.8.8.8）", @[@"/usr/sbin/traceroute", @"-n", @"-w", @"1", @"-q", @"1", @"-m", @"30", @"8.8.8.8"], YES, NO},
        {@"ARP 快取", @[@"/usr/sbin/arp", @"-a", @"-n"], YES, NO},
        {@"Proxy 設定", @[@"/usr/sbin/scutil", @"--proxy"], YES, YES},
        {@"環境變數", @[@"/usr/bin/env"], YES, NO},
        {@"系統概要", @[@"/usr/sbin/system_profiler", @"SPSoftwareDataType"], YES, YES},
        {@"硬體資產資訊", @[@"/usr/sbin/system_profiler", @"SPHardwareDataType", @"SPMemoryDataType"], YES, YES},
        {@"磁碟容量資訊", @[@"/bin/df", @"-H"], YES, YES},
        {@"處理程序與服務對照", @[@"/bin/ps", @"-axo", @"pid,ppid,user,%cpu,%mem,comm"], YES, NO},
        {@"目前帳號與權限", @[@"/usr/bin/id"], YES, NO},
        {@"系統帳號列表", @[@"/usr/bin/dscl", @".", @"-list", @"/Users", @"UniqueID"], YES, NO},
        {@"裝置管理描述檔", @[@"/usr/bin/profiles", @"status", @"-type", @"enrollment"], YES, NO},
        {@"時間同步狀態", @[@"/usr/bin/sntp", @"time.apple.com"], YES, YES},
        {@"最近系統錯誤", EventCommand(30), YES, NO},
    };
    return q;
}

struct Result { std::string text; int status = 0; BOOL timeout = NO; };

// 執行一個指令；cancel 變成 true 或逾時就結束它的整個程序群組
Result Run(NSArray<NSString *> *command, const std::shared_ptr<std::atomic<bool>> &cancel, NSDate *deadline) {
    Result r;
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:command[0]];
    t.arguments = [command subarrayWithRange:NSMakeRange(1, command.count - 1)];
    NSPipe *pipe = [NSPipe pipe];
    t.standardOutput = pipe;
    t.standardError = pipe;
    t.standardInput = NSFileHandle.fileHandleWithNullDevice;
    NSError *e = nil;
    if (![t launchAndReturnError:&e]) { r.status = -1; r.text = N2ToUTF8(e.localizedDescription); return r; }
    dispatch_queue_t q = dispatch_queue_create("n2.sysinfo", NULL);
    NSMutableData *data = [NSMutableData data];
    dispatch_group_t g = dispatch_group_create();
    dispatch_group_async(g, q, ^{
        for (;;) {
            NSData *d = pipe.fileHandleForReading.availableData;
            if (!d.length) break;
            @synchronized(data) { if (data.length < kOutputLimit) [data appendData:d]; }   // 超過上限繼續讀完但不保留，指令才不會卡住
        }
    });
    NSDate *limit = [[NSDate dateWithTimeIntervalSinceNow:kCommandTimeout] earlierDate:deadline];
    while (t.isRunning) {
        if (cancel->load() || [limit timeIntervalSinceNow] < 0) {
            r.timeout = !cancel->load();
            // zsh 之下的子程序也一併結束
            NSTask *kill = [NSTask new];
            kill.executableURL = [NSURL fileURLWithPath:@"/usr/bin/pkill"];
            kill.arguments = @[@"-TERM", @"-P", [NSString stringWithFormat:@"%d", t.processIdentifier]];
            if ([kill launchAndReturnError:nil]) [kill waitUntilExit];
            [t terminate];
            [NSThread sleepForTimeInterval:0.3];
            if (t.isRunning) ::kill(t.processIdentifier, SIGKILL);
            break;
        }
        [NSThread sleepForTimeInterval:0.05];
    }
    [t waitUntilExit];
    dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    r.status = r.timeout ? -1 : t.terminationStatus;
    NSData *copy = nil;
    @synchronized(data) { copy = [data copy]; }
    if (copy.length > kOutputLimit) copy = [copy subdataWithRange:NSMakeRange(0, kOutputLimit)];
    // 去掉無效的 UTF-8 與控制字元（保留換行與 Tab）
    NSString *s = [[NSString alloc] initWithData:copy encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:copy encoding:NSISOLatin1StringEncoding] ?: @"";
    NSMutableCharacterSet *bad = [NSCharacterSet.controlCharacterSet mutableCopy];
    [bad removeCharactersInString:@"\n\r\t"];
    s = [[s componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@""];
    r.text = N2ToUTF8([s stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]);
    return r;
}

NSString *Header(void) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [NSString stringWithFormat:@"%@: %@\n%@: %@\n", N2L(@"電腦名稱"), NSHost.currentHost.localizedName ?: @"", N2L(@"擷取時間"), [f stringFromDate:NSDate.date]];
}
}

@interface N2SystemInfo : NSObject
@end

@implementation N2SystemInfo
+ (N2SystemInfo *)shared { static N2SystemInfo *s; static dispatch_once_t once; dispatch_once(&once, ^{ s = [N2SystemInfo new]; }); return s; }

static EditorWindowController *CurrentEditor(void) {
    for (NSWindow *w in @[NSApp.mainWindow ?: [NSNull null], NSApp.keyWindow ?: [NSNull null]])
        if ([w isKindOfClass:NSWindow.class] && [w.windowController isKindOfClass:EditorWindowController.class]) return w.windowController;
    for (NSWindow *w in NSApp.orderedWindows)
        if (w.isVisible && [w.windowController isKindOfClass:EditorWindowController.class]) return w.windowController;
    return nil;
}

// 執行清單中的查詢並插入結果。只有一項時失敗就顯示錯誤；多項（報告）時在該節標示失敗並保留其他結果
- (void)run:(NSArray<NSArray *> *)items in:(EditorWindowController *)ed {
    if (!ed || [ed rejectIfReadOnly]) return;
    sptr_t pos = [ed send:SCI_GETCURRENTPOS];
    NSUInteger count = ed.modificationCount;
    auto cancel = std::make_shared<std::atomic<bool>>(false);

    NSAlert *progress = [NSAlert new];
    progress.messageText = N2L(@"正在收集系統資訊…");
    progress.informativeText = items[0][0];
    [progress addButtonWithTitle:N2L(@"取消")];
    NSProgressIndicator *bar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 260, 16)];
    bar.indeterminate = items.count == 1;
    bar.maxValue = items.count;
    [bar startAnimation:nil];
    progress.accessoryView = bar;
    [progress beginSheetModalForWindow:ed.window completionHandler:^(NSModalResponse r) { if (r == NSAlertFirstButtonReturn) cancel->store(true); }];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:kTotalTimeout];
        NSMutableString *out = [Header() mutableCopy];
        NSUInteger failed = 0;
        NSString *failure = nil;
        for (NSUInteger i = 0; i < items.count && !cancel->load(); i++) {
            NSString *title = items[i][0];
            dispatch_async(dispatch_get_main_queue(), ^{
                progress.informativeText = title;
                bar.doubleValue = i;
            });
            Result r = Run(items[i][1], cancel, deadline);
            [out appendFormat:@"\n==== %@ ====\n", title];
            if (r.status != 0) {
                failed++;
                failure = r.timeout ? N2L(@"執行逾時。") : [NSString stringWithFormat:N2L(@"執行失敗（代碼 %d）。"), r.status];
                [out appendFormat:@"[%@]\n", failure];
            }
            [out appendFormat:@"%@\n", N2FromUTF8(r.text)];
            if (items.count == 1 && r.status != 0) failure = [failure stringByAppendingFormat:@"\n%@", N2FromUTF8(r.text)];
        }
        if (items.count > 1) [out appendFormat:@"\n%@\n", [NSString stringWithFormat:N2L(@"查詢 %lu 項，失敗 %lu 項。"), (unsigned long)items.count, (unsigned long)failed]];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cancel->load()) return;   // 已按取消：不插入
            [ed.window endSheet:progress.window returnCode:NSModalResponseStop];
            if (items.count == 1 && failed) { [ed showMessage:items[0][0] info:failure]; return; }
            if (out.length > kReportLimit) { [ed showMessage:N2L(@"結果超過大小上限，沒有插入內容。") info:nil]; return; }
            [ed insertBlock:out at:pos modification:count selectResult:NO];
        });
    });
}

- (IBAction)insertInfo:(NSMenuItem *)sender {
    const Query &q = Queries()[(size_t)sender.tag];
    [self run:@[@[N2L(q.title), q.command]] in:CurrentEditor()];
}

- (void)form:(NSString *)title info:(NSString *)info view:(NSView *)view first:(NSView *)first ok:(void (^)(EditorWindowController *ed))ok {
    EditorWindowController *ed = CurrentEditor();
    if (!ed || [ed rejectIfReadOnly]) return;
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    if (info) a.informativeText = info;
    a.accessoryView = view;
    [a addButtonWithTitle:N2L(@"確定")];
    [a addButtonWithTitle:N2L(@"取消")];
    if (first) a.window.initialFirstResponder = first;
    [a beginSheetModalForWindow:ed.window completionHandler:^(NSModalResponse r) {
        if (r == NSAlertFirstButtonReturn) dispatch_async(dispatch_get_main_queue(), ^{ ok(ed); });   // 等這個對話框收起來
    }];
}

static NSStackView *Rows(NSArray<NSView *> *views, CGFloat height) {
    NSStackView *s = [NSStackView stackViewWithViews:views];
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    s.spacing = 6;
    s.frame = NSMakeRect(0, 0, 320, height);
    return s;
}
static NSTextField *Input(NSString *value, NSString *placeholder) {
    NSTextField *f = [NSTextField textFieldWithString:value];
    f.placeholderString = placeholder;
    [f.widthAnchor constraintEqualToConstant:300].active = YES;
    return f;
}

- (IBAction)insertReport:(id)sender {
    NSMutableArray<NSButton *> *checks = [NSMutableArray array];
    for (auto &q : Queries()) {
        NSButton *b = [NSButton checkboxWithTitle:N2L(q.title) target:nil action:nil];
        b.state = q.defaultOn ? NSControlStateValueOn : NSControlStateValueOff;
        [checks addObject:b];
    }
    [self form:N2L(@"插入診斷報告…") info:N2L(@"環境變數可能包含密碼或金鑰，請確認後再勾選。") view:Rows(checks, checks.count * 22) first:nil ok:^(EditorWindowController *ed) {
        NSMutableArray *items = [NSMutableArray array];
        for (NSUInteger i = 0; i < checks.count; i++)
            if (checks[i].state == NSControlStateValueOn) [items addObject:@[N2L(Queries()[i].title), Queries()[i].command]];
        if (items.count) [self run:items in:ed]; else NSBeep();
    }];
}

- (IBAction)insertEvents:(id)sender {
    NSTextField *n = Input(@"30", @"1–200");
    [self form:N2L(@"最近系統錯誤…") info:N2L(@"最近一天的錯誤與故障記錄，顯示最後幾筆（1～200）。") view:Rows(@[n], 24) first:n ok:^(EditorWindowController *ed) {
        NSInteger count = n.integerValue;
        if (count < 1 || count > 200) { NSBeep(); return; }
        [self run:@[@[N2L(@"最近系統錯誤"), EventCommand(count)]] in:ed];
    }];
}

// 主機名稱只接受 ASCII 主機名稱、IPv4、IPv6，且不能以 - 開頭（避免被當成指令選項）
static BOOL ValidHost(NSString *h) {
    static NSCharacterSet *bad;
    if (!bad) bad = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_:%"].invertedSet;
    return h.length && h.length <= 253 && ![h hasPrefix:@"-"] && [h rangeOfCharacterFromSet:bad].location == NSNotFound;
}

- (IBAction)insertDnsQuery:(id)sender {
    NSTextField *host = Input(@"", @"example.com"), *server = Input(@"", N2L(@"DNS 伺服器（可留空）"));
    NSPopUpButton *type = [NSPopUpButton new];
    [type addItemsWithTitles:@[@"A", @"AAAA", @"MX", @"TXT", @"CNAME", @"NS", @"SOA", @"SRV", @"PTR"]];
    [self form:N2L(@"DNS 查詢…") info:nil view:Rows(@[host, server, type], 90) first:host ok:^(EditorWindowController *ed) {
        NSString *h = host.stringValue, *s = server.stringValue, *t = type.titleOfSelectedItem;
        if (!ValidHost(h) || (s.length && !ValidHost(s))) { [ed showMessage:N2L(@"請輸入有效的主機名稱或 IP。") info:nil]; return; }
        NSMutableArray *cmd = [@[@"/usr/bin/dig", @"+time=5", @"+tries=2"] mutableCopy];
        if (s.length) [cmd addObject:[@"@" stringByAppendingString:s]];
        if ([t isEqualToString:@"PTR"]) [cmd addObjectsFromArray:@[@"-x", h]]; else [cmd addObjectsFromArray:@[h, t]];
        [self run:@[@[[NSString stringWithFormat:@"%@ %@ %@", N2L(@"DNS 查詢"), h, t], cmd]] in:ed];
    }];
}

- (IBAction)insertTcpTest:(id)sender {
    NSTextField *host = Input(@"", @"example.com"), *port = Input(@"443", @"1–65535");
    [self form:N2L(@"TCP 連線測試…") info:nil view:Rows(@[host, port], 56) first:host ok:^(EditorWindowController *ed) {
        NSInteger p = port.integerValue;
        if (!ValidHost(host.stringValue) || p < 1 || p > 65535) { [ed showMessage:N2L(@"請輸入有效的主機與連接埠（1～65535）。") info:nil]; return; }
        NSArray *cmd = @[@"/usr/bin/nc", @"-z", @"-v", @"-G", @"10", @"-w", @"10", host.stringValue, [NSString stringWithFormat:@"%ld", (long)p]];
        [self run:@[@[[NSString stringWithFormat:@"%@ %@:%ld", N2L(@"TCP 連線測試"), host.stringValue, (long)p], cmd]] in:ed];
    }];
}

#pragma mark - 開始

- (IBAction)openTarget:(NSMenuItem *)sender {
    NSString *target = sender.representedObject;
    NSURL *u = [target hasPrefix:@"/"] ? [NSURL fileURLWithPath:target] : [NSURL URLWithString:target];
    if (![target hasPrefix:@"/"] || [NSFileManager.defaultManager fileExistsAtPath:target]) { if ([NSWorkspace.sharedWorkspace openURL:u]) return; }
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:N2L(@"無法開啟「%@」。"), sender.title];
    [a runModal];
}

// 檔案總管：有已儲存的文件時開啟它的資料夾，否則開啟個人資料夾
- (IBAction)openFinder:(id)sender {
    Document *d = CurrentEditor().doc;
    if (d.fileURL || d.archiveLink) [CurrentEditor() performSelector:@selector(revealInFinder:) withObject:sender];
    else [NSWorkspace.sharedWorkspace openURL:NSFileManager.defaultManager.homeDirectoryForCurrentUser];
}

// 預設瀏覽器：只啟動，不附網址
- (IBAction)openBrowser:(id)sender {
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:@"https://example.com/"]];
    if (app) [NSWorkspace.sharedWorkspace openApplicationAtURL:app configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    else NSBeep();
}

- (IBAction)openHosts:(id)sender {
    [NSDocumentController.sharedDocumentController openDocumentWithContentsOfURL:[NSURL fileURLWithPath:@"/etc/hosts"] display:YES
        completionHandler:^(NSDocument *d, BOOL already, NSError *e) { if (e) [NSApp presentError:e]; }];
}

- (IBAction)showCharacters:(id)sender { [NSApp orderFrontCharacterPalette:sender]; }

- (IBAction)toggleDesktopGrayscale:(id)sender {
    if (N2ToggleDesktopGrayscale()) return;
    NSAlert *a = [NSAlert new];
    a.alertStyle = NSAlertStyleWarning;
    a.messageText = N2L(@"無法切換全桌面灰階。");
    [a runModal];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(toggleDesktopGrayscale:)) {
        item.state = N2DesktopGrayscaleEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    }
    for (SEL s : {@selector(insertInfo:), @selector(insertReport:), @selector(insertEvents:), @selector(insertDnsQuery:), @selector(insertTcpTest:)})
        if (item.action == s) { EditorWindowController *ed = CurrentEditor(); return ed && !ed.doc.isCryptoLocked && !ed.window.attachedSheet; }
    return YES;
}
@end

static NSMenuItem *Add(NSMenu *m, NSString *zh, SEL action) {
    NSMenuItem *it = [m addItemWithTitle:N2L(zh) action:action keyEquivalent:@""];
    it.target = N2SystemInfo.shared;
    return it;
}

void N2BuildSystemInfoMenu(NSMenu *m) {
    Add(m, @"插入診斷報告…", @selector(insertReport:));
    [m addItem:NSMenuItem.separatorItem];
    for (size_t i = 0; i + 1 < Queries().size(); i++) Add(m, Queries()[i].title, @selector(insertInfo:)).tag = (NSInteger)i;
    [m addItem:NSMenuItem.separatorItem];
    Add(m, @"最近系統錯誤…", @selector(insertEvents:));
    Add(m, @"DNS 查詢…", @selector(insertDnsQuery:));
    Add(m, @"TCP 連線測試…", @selector(insertTcpTest:));
}

void N2BuildStartMenu(NSMenu *m) {
    auto target = [](NSMenu *menu, NSString *zh, NSString *where) { Add(menu, zh, @selector(openTarget:)).representedObject = where; };
    NSString *util = @"/System/Applications/Utilities/", *apps = @"/System/Applications/";
    Add(m, @"Finder", @selector(openFinder:));
    target(m, @"系統設定", @"x-apple.systempreferences:");
    Add(m, @"全桌面灰階", @selector(toggleDesktopGrayscale:));
    target(m, @"使用者與群組", @"x-apple.systempreferences:com.apple.Users-Groups-Settings.extension");
    Add(m, @"預設瀏覽器", @selector(openBrowser:));
    target(m, @"活動監視器", [util stringByAppendingString:@"Activity Monitor.app"]);
    target(m, @"終端機", [util stringByAppendingString:@"Terminal.app"]);
    target(m, @"螢幕共享", [util stringByAppendingString:@"Screen Sharing.app"]);
    target(m, @"計算機", [apps stringByAppendingString:@"Calculator.app"]);
    target(m, @"截圖", [util stringByAppendingString:@"Screenshot.app"]);
    Add(m, @"字元檢視器", @selector(showCharacters:));
    target(m, @"軟體更新", @"x-apple.systempreferences:com.apple.Software-Update-Settings.extension");
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *sub = [m addItemWithTitle:N2L(@"系統工具") action:nil keyEquivalent:@""];
    NSMenu *t = [[NSMenu alloc] initWithTitle:sub.title];
    sub.submenu = t;
    target(t, @"系統資訊", [util stringByAppendingString:@"System Information.app"]);
    target(t, @"主控台（記錄）", [util stringByAppendingString:@"Console.app"]);
    target(t, @"網路", @"x-apple.systempreferences:com.apple.Network-Settings.extension");
    target(t, @"登入項目與背景程式", @"x-apple.systempreferences:com.apple.LoginItems-Settings.extension");
    target(t, @"磁碟工具程式", [util stringByAppendingString:@"Disk Utility.app"]);
    target(t, @"防火牆", @"x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall");
    target(t, @"鑰匙圈存取", [NSFileManager.defaultManager fileExistsAtPath:@"/System/Library/CoreServices/Applications/Keychain Access.app"]
        ? @"/System/Library/CoreServices/Applications/Keychain Access.app" : [util stringByAppendingString:@"Keychain Access.app"]);
    Add(t, @"編輯 hosts 檔案", @selector(openHosts:));
}
