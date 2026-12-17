// 命令列參數（對應 Windows 版「說明 → 命令列參數」）。已經有一個 Notepad2XS 在執行時，把要求轉交給它
#import "EditorExtras.h"
#import "Document.h"
#import "Localization.h"
#import "N2Common.h"
#import "ScintillaView.h"
#import "Settings.h"
#import "SyntaxStyles.h"
#include "CommandLineCore.h"

using xs::cmdline::Options;

static NSString *const kRequest = @"local.notepad2xs.mac.commandline";
static Options gLaunch;   // 這次啟動的參數

static NSString *HelpText(void) {
    return N2L(@"用法：n2xs [參數] [檔案…]\n\n"
               "-e, --encoding 編碼\t檔案來源編碼（utf8、utf8sig、unicode、unicodebe、big5、gb18030、shiftjis、cp1252）\n"
               "--crlf、--lf、--cr\t換行格式\n"
               "-g, --goto 行[,欄]\t跳至指定位置（-g -1 表示檔案結尾）\n"
               "-gs 起點:終點\t依字元位置選取文字（例如 -gs 10:20）\n"
               "-m 文字\t尋找文字（-m- 最後一個、-mr 正規表示式、-mb 反斜線符號，可合併成 -m-r）\n"
               "-l\t自動重新載入已修改的檔案\n"
               "-q\t檔案不存在時直接建立，不詢問\n"
               "-s 語法\t指定語法（例如 python）；-d 純文字、-h HTML、-x XML\n"
               "-c\t新增文件並貼上剪貼簿內容\n"
               "-b\t新增剪貼簿收集板：之後複製的文字會自動加到文件\n"
               "-n\t在新視窗開啟\n"
               "-p X,Y,寬,高\t視窗位置與大小（由螢幕左上角起算）\n"
               "-t 標題\t視窗標題\n"
               "-i\t啟動後縮到選單列\n"
               "-o\t視窗保持在最上層\n"
               "-z\t略過下一個參數\n"
               "--help、--version\t顯示說明、版本");
}

static NSString *Version(void) { return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]; }

BOOL N2CommandLineMain(int argc, const char *argv[]) {
    // 參數由這裡處理，不要讓系統把「10,5」之類的值當成檔案開啟
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"NSTreatUnknownArgumentsAsOpen": @"NO"}];
    std::vector<std::string> args(argv + 1, argv + argc);
    gLaunch = xs::cmdline::parse(args);
    if (!gLaunch.error.empty() || gLaunch.help || gLaunch.version) {
        [N2Settings registerDefaults];
        if (!gLaunch.error.empty()) {
            fprintf(stderr, "%s%s\n\n", N2L(@"看不懂的參數：").UTF8String, gLaunch.error.c_str());
            fprintf(stderr, "%s\n", HelpText().UTF8String);
            exit(2);
        }
        if (gLaunch.version) printf("Notepad2XS %s\n", Version().UTF8String);
        else printf("%s\n", HelpText().UTF8String);
        return YES;
    }
    // 相對路徑以執行指令的資料夾為準
    NSString *cwd = NSFileManager.defaultManager.currentDirectoryPath;
    for (auto &f : gLaunch.files) {
        NSString *p = [NSFileManager.defaultManager stringWithFileSystemRepresentation:f.c_str() length:f.size()].stringByExpandingTildeInPath;
        f = N2ToUTF8((p.isAbsolutePath ? p : [cwd stringByAppendingPathComponent:p]).stringByStandardizingPath);
    }
    if (gLaunch.empty()) return NO;
    for (NSRunningApplication *a in [NSRunningApplication runningApplicationsWithBundleIdentifier:NSBundle.mainBundle.bundleIdentifier ?: @""]) {
        if (a.processIdentifier == getpid()) continue;
        NSMutableArray *list = [NSMutableArray array];
        for (const auto &s : args) [list addObject:[NSString stringWithUTF8String:s.c_str()] ?: @""];
        [NSDistributedNotificationCenter.defaultCenter postNotificationName:kRequest object:NSBundle.mainBundle.bundleIdentifier
            userInfo:@{@"arguments": list, @"directory": cwd} deliverImmediately:YES];
        [a activateWithOptions:NSApplicationActivateIgnoringOtherApps];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        return YES;
    }
    return NO;
}

BOOL N2CommandLineOpensDocument(void) { return !gLaunch.files.empty() || gLaunch.paste || gLaunch.collector; }

#pragma mark - 套用到文件

static BOOL EncodingFor(const std::string &name, N2Encoding *out) {
    static const std::pair<const char *, N2Encoding> map[] = {{"utf8", N2EncodingUTF8}, {"utf8bom", N2EncodingUTF8BOM}, {"utf16le", N2EncodingUTF16LE},
        {"utf16be", N2EncodingUTF16BE}, {"big5", N2EncodingBig5}, {"gb18030", N2EncodingGB18030}, {"shiftjis", N2EncodingShiftJIS}, {"cp1252", N2EncodingWindows1252}};
    for (auto &m : map) if (name == m.first) { *out = m.second; return YES; }
    return NO;
}

static NSString *LanguageFor(const std::string &name) {
    NSString *want = N2FromUTF8(name).lowercaseString;
    for (NSString *i in N2SyntaxLanguageIDs())
        if ([i isEqualToString:want] || [N2SyntaxDisplayName(i).lowercaseString isEqualToString:want]) return i;
    NSString *byExtension = N2SyntaxLanguageForFileName([@"x." stringByAppendingString:want]);
    return [byExtension isEqualToString:@"text"] ? nil : byExtension;
}

// 剪貼簿收集板：剪貼簿的文字有變動就加到文件最後，關閉文件即停止
static void StartCollector(Document *doc) {
    __weak Document *weak = doc;
    __block NSInteger seen = NSPasteboard.generalPasteboard.changeCount;
    [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t) {
        Document *d = weak;
        if (!d || ![NSDocumentController.sharedDocumentController.documents containsObject:d]) { [t invalidate]; return; }
        if (NSPasteboard.generalPasteboard.changeCount == seen) return;
        seen = NSPasteboard.generalPasteboard.changeCount;
        NSString *text = NSApp.isActive ? nil : [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];   // 在本程式內複製的不收集
        ScintillaView *v = d.editor.primarySci;
        if (!text.length || [v message:SCI_GETREADONLY]) return;
        NSData *u = [[text stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        [v message:SCI_APPENDTEXT wParam:u.length lParam:(sptr_t)u.bytes];
        [v message:SCI_CONVERTEOLS wParam:[v message:SCI_GETEOLMODE]];
        [v message:SCI_GOTOPOS wParam:[v message:SCI_GETLENGTH]];
    }];
}

static void Apply(const Options &o, Document *doc) {
    EditorWindowController *ed = doc.editor;
    NSWindow *w = ed.window;
    if (!ed) return;
    N2Encoding enc;
    if (EncodingFor(o.encoding, &enc) && !doc.isCryptoLocked && !doc.isImageDocument) {
        if (!doc.fileURL || !ed.textAsUTF8.length) doc.encoding = enc;
        else if (!doc.archiveLink && !doc.isDocumentEdited) {
            NSError *e = nil;
            if (![doc reloadWithEncoding:enc error:&e] && e) [w presentError:e];
        }
    }
    if (!o.language.empty()) {
        if (NSString *lang = LanguageFor(o.language)) { doc.languageID = lang; [ed applyLanguage]; } else NSBeep();
    }
    if (o.eol >= 0 && o.eol != doc.eolMode && !doc.isCryptoLocked) {
        const BOOL hasText = ed.textAsUTF8.length > 0;
        doc.eolMode = o.eol;
        for (ScintillaView *v in ed.allViews) [v message:SCI_SETEOLMODE wParam:o.eol];
        if (hasText) { [ed.primarySci message:SCI_CONVERTEOLS wParam:o.eol]; [doc updateChangeCount:NSChangeDone]; }
    }
    if (o.paste) [ed.primarySci message:SCI_PASTE];
    if (o.collector) StartCollector(doc);
    if (o.autoReload) ed.alwaysAutoReload = YES;
    if (o.newWindow && w.tabGroup.windows.count > 1) [w moveTabToNewWindow:nil];
    if (o.hasFrame) {
        const CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
        [w setFrame:[w constrainFrameRect:NSMakeRect(o.x, top - o.y - o.height, o.width, o.height) toScreen:nil] display:YES];
    }
    if (o.onTop) w.level = NSFloatingWindowLevel;
    if (!o.title.empty()) [ed setTitleExcerpt:N2FromUTF8(o.title)];
    if (doc.isCryptoLocked) return;   // 還沒解密：位置沒有意義
    if (o.hasGoto) {
        const sptr_t line = o.line < 0 ? [ed send:SCI_GETLINECOUNT] - 1 : MIN((sptr_t)o.line, [ed send:SCI_GETLINECOUNT]) - 1;
        [ed send:SCI_ENSUREVISIBLEENFORCEPOLICY w:line];
        [ed send:SCI_GOTOPOS w:o.line < 0 ? [ed send:SCI_GETLENGTH] : [ed send:SCI_FINDCOLUMN w:line l:o.column - 1]];
    }
    if (o.hasRange) {
        const sptr_t length = [ed send:SCI_GETLENGTH];
        const auto at = [&](long n) { const sptr_t p = [ed send:SCI_POSITIONRELATIVE w:0 l:n]; return n == 0 ? (sptr_t)0 : p ? p : length; };
        [ed send:SCI_SETSEL w:at(o.rangeStart) l:at(o.rangeEnd)];
    }
    if (o.hasMatch) {
        NSString *text = N2FromUTF8(o.matchEscapes && !o.matchRegex ? xs::cmdline::unescape(o.match) : o.match);
        if (!o.hasGoto && !o.hasRange) [ed send:SCI_GOTOPOS w:o.matchLast ? [ed send:SCI_GETLENGTH] : 0];
        if ([ed findString:text options:o.matchRegex ? N2FindRegex : 0 forward:!o.matchLast] != N2FindFound) NSBeep();
    }
    [ed updateStatus];
}

static void NewDocument(const Options &o) {
    NSError *e = nil;
    // 剛啟動、還沒動過的空白文件直接拿來用
    for (NSDocument *d in NSDocumentController.sharedDocumentController.documents)
        if ([d isKindOfClass:Document.class] && !d.fileURL && !d.isDocumentEdited && !((Document *)d).editor.textAsUTF8.length && !((Document *)d).cloud) { Apply(o, (Document *)d); return; }
    Document *d = [NSDocumentController.sharedDocumentController openUntitledDocumentAndDisplay:YES error:&e];
    if (d) Apply(o, d); else if (e) [NSApp presentError:e];
}

static void Run(const Options &o) {
    [NSApp activateIgnoringOtherApps:YES];
    if (o.files.empty()) { if (!o.empty() && !(o.menuBar && !o.paste && !o.collector && o.title.empty())) NewDocument(o); }
    NSFileManager *fm = NSFileManager.defaultManager;
    for (const auto &f : o.files) {
        NSString *path = N2FromUTF8(f);
        BOOL folder = NO;
        if (![fm fileExistsAtPath:path isDirectory:&folder]) {
            if (!o.create) {
                NSAlert *a = [NSAlert new];
                a.messageText = N2L(@"檔案不存在，要建立嗎？");
                a.informativeText = path;
                [a addButtonWithTitle:N2L(@"建立")];
                [a addButtonWithTitle:N2L(@"取消")];
                if ([a runModal] != NSAlertFirstButtonReturn) continue;
            }
            NSError *e = nil;
            if (![NSData.data writeToFile:path options:NSDataWritingWithoutOverwriting error:&e]) { [NSApp presentError:e]; continue; }
        } else if (folder) { NSBeep(); continue; }
        const Options copy = o;
        [NSDocumentController.sharedDocumentController openDocumentWithContentsOfURL:[NSURL fileURLWithPath:path] display:YES
            completionHandler:^(NSDocument *d, BOOL already, NSError *e) {
            if (e) { [NSApp presentError:e]; return; }
            if ([d isKindOfClass:Document.class]) Apply(copy, (Document *)d);
        }];
    }
    if (o.menuBar) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ N2HideToMenuBar(); });
}

void N2CommandLineLaunched(void) {
    [NSDistributedNotificationCenter.defaultCenter addObserverForName:kRequest object:NSBundle.mainBundle.bundleIdentifier queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *n) {
        NSArray *list = n.userInfo[@"arguments"];
        NSString *cwd = n.userInfo[@"directory"];
        if (![list isKindOfClass:NSArray.class] || ![cwd isKindOfClass:NSString.class]) return;
        std::vector<std::string> args;
        for (id s in list) if ([s isKindOfClass:NSString.class]) args.push_back(N2ToUTF8(s));
        Options o = xs::cmdline::parse(args);
        if (!o.error.empty()) return;
        for (auto &f : o.files) {
            NSString *p = N2FromUTF8(f).stringByExpandingTildeInPath;
            f = N2ToUTF8((p.isAbsolutePath ? p : [cwd stringByAppendingPathComponent:p]).stringByStandardizingPath);
        }
        Run(o);
    }];
    if (!gLaunch.empty()) Run(gLaunch);
}

#pragma mark - 說明視窗

void N2ShowCommandLineHelp(void) {
    NSString *tool = [NSBundle.mainBundle pathForResource:@"n2xs" ofType:nil] ?: @"";
    NSString *install = [NSString stringWithFormat:@"sudo mkdir -p /usr/local/bin && sudo ln -sf '%@' /usr/local/bin/n2xs",
                         [tool stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 640, 330)];
    s.hasVerticalScroller = YES;
    s.borderType = NSBezelBorder;
    NSTextView *t = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 622, 330)];
    t.editable = NO;
    t.textContainerInset = NSMakeSize(6, 6);
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:170 options:@{}]];
    ps.headIndent = 170;
    ps.paragraphSpacing = 3;
    NSString *text = [NSString stringWithFormat:@"%@\n\n%@\n%@", HelpText(), N2L(@"要在「終端機」使用 n2xs 指令，請先貼上這行安裝一次："), install];
    [t.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:text
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12], NSParagraphStyleAttributeName: ps, NSForegroundColorAttributeName: NSColor.textColor}]];
    s.documentView = t;
    NSAlert *a = [NSAlert new];
    a.messageText = N2L(@"命令列參數");
    a.accessoryView = s;
    [a addButtonWithTitle:N2L(@"確定")];
    [a addButtonWithTitle:N2L(@"拷貝安裝指令")];
    if ([a runModal] == NSAlertSecondButtonReturn) {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:install forType:NSPasteboardTypeString];
    }
}
