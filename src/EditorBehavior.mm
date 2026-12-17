// 補齊 Windows 版的設定與視窗行為：自動換行設定、算式進位、執行工具前儲存、⌘／⌃＋滾輪、加速單字導覽、
// 標題列的文字摘要與語言指示、固定視窗位置、縮到選單列、設定檔管理
#import "EditorExtras.h"
#import "Document.h"
#import "FindPanel.h"
#import "Localization.h"
#import "N2Common.h"
#import "ScintillaView.h"
#import "Settings.h"
#import "SyntaxStyles.h"
#import <Carbon/Carbon.h>
#import <objc/runtime.h>
#include "ExecuteCore.h"

extern bool N2FastWordNavigation;   // Scintilla Document.cxx

static NSUserDefaults *UD(void) { return NSUserDefaults.standardUserDefaults; }
static NSInteger Int(NSString *key, NSInteger lo, NSInteger hi) { return MIN(hi, MAX(lo, [UD() integerForKey:key])); }
static NSControlStateValue State(BOOL on) { return on ? NSControlStateValueOn : NSControlStateValueOff; }

@interface EditorWindowController (BehaviorPrivate)
- (NSURL *)plainFileURL;
- (void)runForm:(NSString *)title info:(NSString *)info accessory:(NSView *)view first:(NSView *)first ok:(void (^)(void))ok;
- (std::string)rangeText:(sptr_t)a to:(sptr_t)b;
@end

static NSArray<EditorWindowController *> *Editors(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSDocument *d in NSDocumentController.sharedDocumentController.documents)
        if ([d isKindOfClass:Document.class] && ((Document *)d).editor) [a addObject:((Document *)d).editor];
    return a;
}

@implementation EditorWindowController (Behavior)

#pragma mark - 自動換行設定

static NSArray *WrapIndents(void) {
    return @[@"不縮排", @"縮排 1 個字元", @"縮排 2 個字元", @"縮排 1 層", @"縮排 2 層", @"與第一個顯示行相同", @"比第一個顯示行多縮排 1 層"];
}
static NSArray *WrapBefore(void) { return @[@"換行前不顯示標記", @"換行前顯示標記（文字旁）", @"換行前顯示標記（邊界旁）"]; }
static NSArray *WrapAfter(void) { return @[@"換行後不顯示標記", @"換行後顯示標記（文字旁）", @"換行後顯示標記（邊界旁）"]; }
static NSArray *WrapModes(void) { return @[@"在單字之間換行", @"在任意字元之間換行"]; }

- (void)applyWrapSettings:(ScintillaView *)v {
    const int mode = !self.effectiveWordWrap ? SC_WRAP_NONE : Int(N2KeyWrapMode, 0, 1) ? SC_WRAP_CHAR : SC_WRAP_WORD;
    if ([v message:SCI_GETWRAPMODE] != mode) [v message:SCI_SETWRAPMODE wParam:mode];
    const NSInteger indent = Int(N2KeyWrapIndent, 0, 6), tab = N2Settings.tabWidth;
    const int start[] = {0, 1, 2, (int)tab, (int)tab * 2, 0, 0};
    [v message:SCI_SETWRAPINDENTMODE wParam:indent == 5 ? SC_WRAPINDENT_SAME : indent == 6 ? SC_WRAPINDENT_INDENT : SC_WRAPINDENT_FIXED];
    [v message:SCI_SETWRAPSTARTINDENT wParam:start[indent]];
    NSInteger before = Int(N2KeyWrapMarkBefore, 0, 2), after = Int(N2KeyWrapMarkAfter, 0, 2);
    if (!before && !after) before = 2;   // 從選單打開「自動換行符號」時至少要看得到一種
    int flags = 0, location = 0;
    if (N2Settings.wrapSymbols) {
        if (before) flags |= SC_WRAPVISUALFLAG_END;
        if (after) flags |= SC_WRAPVISUALFLAG_START;
        if (before == 1) location |= SC_WRAPVISUALFLAGLOC_END_BY_TEXT;
        if (after == 1) location |= SC_WRAPVISUALFLAGLOC_START_BY_TEXT;
    }
    [v message:SCI_SETWRAPVISUALFLAGS wParam:flags];
    [v message:SCI_SETWRAPVISUALFLAGSLOCATION wParam:location];
}

- (IBAction)showWrapSettings:(id)sender {
    const BOOL shown = N2Settings.wrapSymbols;
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 340, 124)];
    NSMutableArray<NSPopUpButton *> *popups = [NSMutableArray array];
    NSArray *lists = @[WrapIndents(), WrapBefore(), WrapAfter(), WrapModes()];
    NSInteger values[] = {Int(N2KeyWrapIndent, 0, 6), shown ? Int(N2KeyWrapMarkBefore, 0, 2) : 0, shown ? Int(N2KeyWrapMarkAfter, 0, 2) : 0, Int(N2KeyWrapMode, 0, 1)};
    for (NSUInteger i = 0; i < lists.count; i++) {
        NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 96 - 32 * (CGFloat)i, 340, 26) pullsDown:NO];
        for (NSString *t in lists[i]) [p addItemWithTitle:N2L(t)];
        [p selectItemAtIndex:values[i]];
        [view addSubview:p];
        [popups addObject:p];
    }
    [self runForm:N2L(@"自動換行設定") info:nil accessory:view first:nil ok:^{
        const NSInteger before = popups[1].indexOfSelectedItem, after = popups[2].indexOfSelectedItem;
        [UD() setInteger:popups[0].indexOfSelectedItem forKey:N2KeyWrapIndent];
        [UD() setInteger:popups[3].indexOfSelectedItem forKey:N2KeyWrapMode];
        N2Settings.wrapSymbols = before || after;
        if (before || after) {
            [UD() setInteger:before forKey:N2KeyWrapMarkBefore];
            [UD() setInteger:after forKey:N2KeyWrapMarkAfter];
        }
    }];
}

#pragma mark - 算式答案的進位

- (IBAction)setMathBase:(NSMenuItem *)sender { [UD() setInteger:sender.tag forKey:N2KeyMathBase]; }
- (void)cycleMathBase:(id)sender {
    if ([self evaluatedExpressionForMode:[UD() integerForKey:N2KeyEvalMode]]) [UD() setInteger:(Int(N2KeyMathBase, 0, 3) + 1) % 4 forKey:N2KeyMathBase];
}

#pragma mark - 執行工具前儲存

- (IBAction)setSaveBeforeTools:(NSMenuItem *)sender { [UD() setInteger:sender.tag forKey:N2KeySaveBeforeTools]; }

- (void)saveBeforeRunningTool:(void (^)(void))run {
    Document *d = self.doc;
    if (Int(N2KeySaveBeforeTools, 0, 2) == N2SaveToolsOff || !d.isDocumentEdited || d.isCryptoLocked) { run(); return; }
    [d saveDocumentWithDelegate:self didSaveSelector:@selector(toolDocument:didSave:context:) contextInfo:(void *)CFBridgingRetain([run copy])];
}
- (void)toolDocument:(NSDocument *)doc didSave:(BOOL)saved context:(void *)context {
    void (^run)(void) = CFBridgingRelease(context);
    if (saved) dispatch_async(dispatch_get_main_queue(), run);   // 取消或存檔失敗：不執行
}

#pragma mark - 標題：文字摘要與語言指示

static const void *kExcerptKey = &kExcerptKey, *kReloadKey = &kReloadKey;

- (void)setTitleExcerpt:(NSString *)text {
    objc_setAssociatedObject(self, kExcerptKey, text.length ? text : nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [self synchronizeWindowTitleWithDocumentName];
}
- (BOOL)alwaysAutoReload { return [objc_getAssociatedObject(self, kReloadKey) boolValue]; }
- (void)setAlwaysAutoReload:(BOOL)on { objc_setAssociatedObject(self, kReloadKey, @(on), OBJC_ASSOCIATION_RETAIN_NONATOMIC); }

// 目前輸入法的語言代號（ZH、JA、EN…）
static NSString *InputLanguage(void) {
    TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
    if (!source) return nil;
    NSArray *languages = (__bridge NSArray *)TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages);
    NSString *code = [[languages.firstObject componentsSeparatedByString:@"-"].firstObject uppercaseString];
    CFRelease(source);
    return code;
}

- (NSString *)decoratedTitle:(NSString *)title {
    NSString *excerpt = objc_getAssociatedObject(self, kExcerptKey);
    if (excerpt) title = [NSString stringWithFormat:@"「%@」", excerpt];
    const NSInteger mode = Int(N2KeyLanguageIndicator, 0, 2);
    NSString *language = mode == N2IndicatorOff ? nil : InputLanguage();
    if (language.length && !(mode == N2IndicatorNonEnglish && [language isEqualToString:@"EN"])) title = [title stringByAppendingFormat:@" [%@]", language];
    return title;
}

- (IBAction)chooseTitleMode:(NSMenuItem *)sender {
    for (EditorWindowController *ed in Editors()) objc_setAssociatedObject(ed, kExcerptKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [UD() setInteger:sender.tag forKey:N2KeyTitleMode];
    for (EditorWindowController *ed in Editors()) [ed synchronizeWindowTitleWithDocumentName];
}
- (IBAction)setLanguageIndicator:(NSMenuItem *)sender { [UD() setInteger:sender.tag forKey:N2KeyLanguageIndicator]; }

// 文字摘要：用選取的文字當標題（只影響這個視窗），空白與換行合併成一個空格，最長 127 個字
- (IBAction)showTitleExcerpt:(id)sender {
    if ([self send:SCI_SELECTIONISRECTANGLE]) { NSBeep(); return; }
    NSMutableArray *words = [NSMutableArray array];
    NSString *selected = self.selectedText;
    if (selected.length > 1024) selected = [selected substringToIndex:[selected rangeOfComposedCharacterSequenceAtIndex:1024].location];
    for (NSString *w in [selected componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) if (w.length) [words addObject:w];
    NSString *text = [words componentsJoinedByString:@" "];
    if (text.length > 127) text = [[text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:124].location] stringByAppendingString:@"..."];
    [self setTitleExcerpt:text];   // 沒有選取：恢復一般標題
}

#pragma mark - 固定視窗位置

// 每種螢幕大小各記一組（與 Windows 版相同）
static NSString *StickyKey(void) {
    NSSize s = NSScreen.screens.firstObject.frame.size;
    return [NSString stringWithFormat:@"StickyWindowFrame %.0fx%.0f", s.width, s.height];
}
- (BOOL)applyStickyFrame {
    if (![UD() boolForKey:N2KeyStickyWindow]) return NO;
    NSRect r = NSRectFromString([UD() stringForKey:StickyKey()] ?: @"");
    if (r.size.width < self.window.minSize.width || r.size.height < self.window.minSize.height) return NO;
    [self.window setFrame:[self.window constrainFrameRect:r toScreen:nil] display:NO];
    return YES;
}
- (IBAction)toggleStickyWindow:(id)sender {
    const BOOL on = ![UD() boolForKey:N2KeyStickyWindow];
    if (on) [UD() setObject:NSStringFromRect(self.window.frame) forKey:StickyKey()];
    [UD() setBool:on forKey:N2KeyStickyWindow];
    if (on) [self showMessage:N2L(@"已記住目前的視窗位置與大小。") info:N2L(@"之後開啟的新視窗都會使用這個位置與大小。要改成其他位置時，請先關閉這個選項，移動視窗後再開啟。")];
}

#pragma mark - 選單狀態

- (BOOL)validateBehaviorItem:(NSMenuItem *)item handled:(BOOL *)handled {
    const SEL a = item.action;
    *handled = YES;
    if (a == @selector(setMathBase:)) item.state = State(item.tag == Int(N2KeyMathBase, 0, 3));
    else if (a == @selector(setSaveBeforeTools:)) item.state = State(item.tag == Int(N2KeySaveBeforeTools, 0, 2));
    else if (a == @selector(chooseTitleMode:)) item.state = State(!objc_getAssociatedObject(self, kExcerptKey) && item.tag == Int(N2KeyTitleMode, 0, 2));
    else if (a == @selector(showTitleExcerpt:)) {
        item.state = State(objc_getAssociatedObject(self, kExcerptKey) != nil);
        return item.state == NSControlStateValueOn || [self send:SCI_GETSELECTIONEND] > [self send:SCI_GETSELECTIONSTART];
    }
    else if (a == @selector(setLanguageIndicator:)) item.state = State(item.tag == Int(N2KeyLanguageIndicator, 0, 2));
    else if (a == @selector(toggleStickyWindow:)) item.state = State([UD() boolForKey:N2KeyStickyWindow]);
    else *handled = NO;
    return YES;
}

@end

static NSMenuItem *Add(NSMenu *menu, NSString *title, SEL action, NSInteger tag = 0, id target = nil) {
    NSMenuItem *it = [menu addItemWithTitle:N2L(title) action:action keyEquivalent:@""];
    it.tag = tag;
    it.target = target;
    return it;
}

void N2BuildTitleMenu(NSMenu *m) {
    Add(m, @"僅檔案名稱", @selector(chooseTitleMode:), N2TitleName);
    Add(m, @"檔案名稱與資料夾", @selector(chooseTitleMode:), N2TitleFolder);
    Add(m, @"完整路徑", @selector(chooseTitleMode:), N2TitleFull);
    Add(m, @"文字摘要", @selector(showTitleExcerpt:));
    [m addItem:NSMenuItem.separatorItem];
    Add(m, @"不顯示語言指示", @selector(setLanguageIndicator:), N2IndicatorOff);
    Add(m, @"顯示語言指示", @selector(setLanguageIndicator:), N2IndicatorOn);
    Add(m, @"顯示語言指示（英文除外）", @selector(setLanguageIndicator:), N2IndicatorNonEnglish);
}

#pragma mark - ⌘／⌃＋滾輪

BOOL N2HandleModifierWheel(ScintillaView *v, NSEvent *e) {
    const NSInteger mode = Int(N2KeyWheelMode, 0, 2);
    if (mode == N2WheelNormal || !(e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl))) return NO;
    if (e.momentumPhase != NSEventPhaseNone) return YES;   // 觸控板放手後的慣性不計
    static double total;
    static NSTimeInterval last;
    if (e.timestamp - last > 0.4 || total * e.scrollingDeltaY < 0) total = 0;
    total += e.scrollingDeltaY;
    const double step = e.hasPreciseScrollingDeltas ? 24 : 0.1;   // 觸控板累積一小段才動一次；一般滾輪每格一次
    if (fabs(total) < step || (mode == N2WheelPage && e.timestamp - last < 0.05)) return YES;
    last = e.timestamp;
    const BOOL up = total > 0;
    total = 0;
    if (mode == N2WheelZoom) [v message:up ? SCI_ZOOMIN : SCI_ZOOMOUT];
    else [v message:SCI_LINESCROLL wParam:0 lParam:([v message:SCI_LINESONSCREEN]) * (up ? -1 : 1)];
    return YES;
}

#pragma mark - 縮到選單列

static NSStatusItem *gStatusItem;
static NSTimeInterval gHiddenAt;

@interface N2MenuBarTarget : NSObject
@end
@implementation N2MenuBarTarget
+ (void)restore {
    if (!gStatusItem) return;
    [NSStatusBar.systemStatusBar removeStatusItem:gStatusItem];
    gStatusItem = nil;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp unhide:nil];
    [NSApp activateIgnoringOtherApps:YES];
}
@end

// 整個程式的視窗一起收起來，Dock 圖示也移除；點選單列圖示、或從 Finder 開啟檔案時恢復
void N2HideToMenuBar(void) {
    if (gStatusItem) return;
    gStatusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSImage *icon = [NSApp.applicationIconImage copy];
    icon.size = NSMakeSize(18, 18);
    gStatusItem.button.image = icon;
    gStatusItem.button.toolTip = @"Notepad2XS";
    gStatusItem.button.target = N2MenuBarTarget.class;
    gStatusItem.button.action = @selector(restore);
    gHiddenAt = NSProcessInfo.processInfo.systemUptime;
    [NSApp hide:nil];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
}

@implementation N2EditorWindow
- (void)miniaturize:(id)sender {
    if ([UD() boolForKey:N2KeyMinimizeToMenuBar]) N2HideToMenuBar(); else [super miniaturize:sender];
}
@end

#pragma mark - 設定檔管理

static NSString *const kFindTextKey = @"SavedFindText", *const kReplaceTextKey = @"SavedReplaceText";
static NSDictionary *gSnapshot;   // 啟動時（或「立即儲存設定」時）已儲存的設定

static NSDictionary *SavedSettings(void) {
    NSDictionary *all = [UD() persistentDomainForName:NSBundle.mainBundle.bundleIdentifier] ?: @{};
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in N2Settings.allKeys) if (all[k]) out[k] = all[k];
    return out;
}
static void RestoreSettings(NSDictionary *saved, NSSet *except) {
    for (NSString *k in N2Settings.allKeys) {
        if ([except containsObject:k]) continue;
        if (saved[k]) { if (![saved[k] isEqual:[UD() objectForKey:k]]) [UD() setObject:saved[k] forKey:k]; }
        else [UD() removeObjectForKey:k];
    }
}

BOOL N2ShouldRememberRecentFiles(void) { return [UD() boolForKey:N2KeyRememberRecent] && Int(N2KeySaveSettingsMode, 0, 2) != N2SaveSettingsNone; }

void N2SettingsWillTerminate(void) {
    const NSInteger mode = Int(N2KeySaveSettingsMode, 0, 2);
    if ([UD() boolForKey:N2KeyRememberFind] && mode != N2SaveSettingsNone) {
        [UD() setObject:N2FindPanel.shared.findString forKey:kFindTextKey];
        [UD() setObject:N2FindPanel.shared.replaceString forKey:kReplaceTextKey];
    } else if (![UD() boolForKey:N2KeyRememberFind]) {
        [UD() removeObjectForKey:kFindTextKey];
        [UD() removeObjectForKey:kReplaceTextKey];
    }
    // 不儲存設定：還原成啟動時的內容，這個選項本身與「記住…」除外
    if (mode != N2SaveSettingsAll) RestoreSettings(gSnapshot, [NSSet setWithObjects:N2KeySaveSettingsMode, N2KeyRememberRecent, N2KeyRememberFind, nil]);
}

@interface N2SettingsManager : NSObject <NSMenuItemValidation>
@end
@implementation N2SettingsManager
+ (N2SettingsManager *)shared { static N2SettingsManager *m; static dispatch_once_t once; dispatch_once(&once, ^{ m = [N2SettingsManager new]; }); return m; }

static void Tell(NSString *message, NSString *info) {
    NSAlert *a = [NSAlert new];
    a.messageText = message;
    if (info) a.informativeText = info;
    [a runModal];
}

- (void)toggleKey:(NSMenuItem *)it {
    NSString *key = it.representedObject;
    const BOOL on = ![UD() boolForKey:key];
    [UD() setBool:on forKey:key];
    if ([key isEqualToString:N2KeyRememberRecent] && !on) [NSDocumentController.sharedDocumentController clearRecentDocuments:nil];
}
- (void)setSaveMode:(NSMenuItem *)it { [UD() setInteger:it.tag forKey:N2KeySaveSettingsMode]; }
- (void)saveNow:(id)sender { gSnapshot = SavedSettings(); [UD() synchronize]; Tell(N2L(@"設定已儲存。"), nil); }
- (void)reload:(id)sender {
    [UD() synchronize];
    if (Int(N2KeySaveSettingsMode, 0, 2) != N2SaveSettingsAll) RestoreSettings(gSnapshot, [NSSet setWithObject:N2KeySaveSettingsMode]);
    [NSNotificationCenter.defaultCenter postNotificationName:N2SettingsChangedNotification object:nil];
    Tell(N2L(@"設定已重新載入。"), nil);
}
- (void)exportSettings:(id)sender {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.nameFieldStringValue = @"Notepad2XS-settings.plist";
    if ([p runModal] != NSModalResponseOK) return;
    NSError *e = nil;
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:@{@"Application": @"Notepad2XS", @"Settings": SavedSettings()}
                                                           format:NSPropertyListXMLFormat_v1_0 options:0 error:&e];
    if (![d writeToURL:p.URL options:NSDataWritingAtomic error:&e]) [NSApp presentError:e];
}
- (void)importSettings:(id)sender {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.allowedFileTypes = @[@"plist"];
    if ([p runModal] != NSModalResponseOK) return;
    NSData *d = [NSData dataWithContentsOfURL:p.URL];
    id root = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:nil error:nil] : nil;
    NSDictionary *in = [root isKindOfClass:NSDictionary.class] && [root[@"Application"] isEqual:@"Notepad2XS"] ? root[@"Settings"] : nil;
    if (![in isKindOfClass:NSDictionary.class]) { Tell(N2L(@"這不是 Notepad2XS 的設定檔。"), nil); return; }
    // 只接受已知的設定，而且型別要和預設值相同
    NSDictionary *defaults = [UD() volatileDomainForName:NSRegistrationDomain];
    NSInteger count = 0;
    for (NSString *k in N2Settings.allKeys) {
        id v = in[k], expected = defaults[k];
        if (!v) continue;
        BOOL ok = NO;
        for (Class c in @[NSNumber.class, NSString.class, NSDictionary.class]) if ([v isKindOfClass:c] && [expected isKindOfClass:c]) ok = YES;
        if (ok) { [UD() setObject:v forKey:k]; count++; }
    }
    Tell([NSString stringWithFormat:N2L(@"已匯入 %ld 項設定。"), (long)count], N2L(@"介面語言要重新啟動後才會改變。"));
}
- (void)revealSettings:(id)sender {
    [UD() synchronize];
    NSString *path = [NSHomeDirectory() stringByAppendingFormat:@"/Library/Preferences/%@.plist", NSBundle.mainBundle.bundleIdentifier];
    if ([NSFileManager.defaultManager fileExistsAtPath:path]) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
    else NSBeep();
}
- (BOOL)validateMenuItem:(NSMenuItem *)it {
    if (it.action == @selector(toggleKey:)) it.state = State([UD() boolForKey:it.representedObject]);
    if (it.action == @selector(setSaveMode:)) it.state = State(it.tag == Int(N2KeySaveSettingsMode, 0, 2));
    return YES;
}
@end

void N2BuildSettingsMenu(NSMenu *m) {
    id t = N2SettingsManager.shared;
    Add(m, @"記住最近使用的檔案", @selector(toggleKey:), 0, t).representedObject = N2KeyRememberRecent;
    Add(m, @"記住搜尋字串", @selector(toggleKey:), 0, t).representedObject = N2KeyRememberFind;
    NSMenu *mode = [[NSMenu alloc] initWithTitle:N2L(@"結束時儲存設定")];
    Add(mode, @"所有設定", @selector(setSaveMode:), N2SaveSettingsAll, t);
    Add(mode, @"最近使用的檔案／搜尋字串", @selector(setSaveMode:), N2SaveSettingsRecentOnly, t);
    Add(mode, @"否", @selector(setSaveMode:), N2SaveSettingsNone, t);
    Add(m, @"結束時儲存設定", nil).submenu = mode;
    [m addItem:NSMenuItem.separatorItem];
    Add(m, @"立即儲存設定", @selector(saveNow:), 0, t);
    Add(m, @"重新載入設定", @selector(reload:), 0, t);
    Add(m, @"匯出設定…", @selector(exportSettings:), 0, t);
    Add(m, @"匯入設定…", @selector(importSettings:), 0, t);
    Add(m, @"在 Finder 中顯示設定檔", @selector(revealSettings:), 0, t);
}

#pragma mark - 其他語言的文字較長

// 固定寬度的按鈕與標籤放不下翻譯時：右邊有空位就加寬，沒有就縮小字級
static void FitControls(NSView *root) {
    for (NSView *v in root.subviews) {
        BOOL button = [v isKindOfClass:NSButton.class] && ![v isKindOfClass:NSPopUpButton.class] && ((NSButton *)v).title.length;
        BOOL label = [v isKindOfClass:NSTextField.class] && !((NSTextField *)v).isEditable && !((NSTextField *)v).cell.wraps && ((NSTextField *)v).stringValue.length;
        if ((button || label) && v.translatesAutoresizingMaskIntoConstraints) {
            NSControl *c = (NSControl *)v;
            const auto need = [&] { return button ? c.intrinsicContentSize.width : c.cell.cellSize.width; };
            if (need() > NSWidth(v.frame) + 1 && (button || c.alignment != NSTextAlignmentRight)) {
                CGFloat limit = NSWidth(root.bounds) - 6;
                for (NSView *o in root.subviews)
                    if (o != v && !o.isHidden && NSMinX(o.frame) >= NSMaxX(v.frame) - 2 && NSMinY(o.frame) < NSMaxY(v.frame) && NSMaxY(o.frame) > NSMinY(v.frame))
                        limit = MIN(limit, NSMinX(o.frame) - 2);
                NSRect f = v.frame;
                f.size.width = MAX(f.size.width, MIN(need(), limit - f.origin.x));
                v.frame = f;
            }
            for (CGFloat size = c.font.pointSize - 0.5; size >= 8.5 && need() > NSWidth(v.frame) + 1; size -= 0.5) c.font = [NSFont systemFontOfSize:size];
        } else if (!button && !label) FitControls(v);
    }
}

#pragma mark - 安裝

static void ApplyGlobals(void) {
    N2MathBase = (int)Int(N2KeyMathBase, 0, 3);
    N2FastWordNavigation = [UD() boolForKey:N2KeyFastWordNavigation];
}

void N2InstallBehavior(void) {
    gSnapshot = SavedSettings();
    ApplyGlobals();
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    // 要比編輯視窗先收到：視窗更新狀態列時要用新的進位
    [nc addObserverForName:N2SettingsChangedNotification object:nil queue:nil usingBlock:^(NSNotification *n) { ApplyGlobals(); }];
    for (NSString *name in @[NSApplicationDidBecomeActiveNotification, NSApplicationDidUnhideNotification])
        [nc addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            if (gStatusItem && NSProcessInfo.processInfo.systemUptime - gHiddenAt > 0.8) [N2MenuBarTarget restore];
        }];
    if (![N2CurrentLanguage() isEqualToString:@"zh-Hant"] && ![N2CurrentLanguage() isEqualToString:@"zh-Hans"])
        [nc addObserverForName:NSWindowDidBecomeKeyNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
            NSWindow *w = n.object;
            if ([w.windowController isKindOfClass:EditorWindowController.class] || [w isKindOfClass:NSSavePanel.class]) return;
            FitControls(w.contentView);
        }];
    [NSDistributedNotificationCenter.defaultCenter addObserverForName:(__bridge NSString *)kTISNotifySelectedKeyboardInputSourceChanged object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (Int(N2KeyLanguageIndicator, 0, 2) != N2IndicatorOff) for (EditorWindowController *ed in Editors()) [ed synchronizeWindowTitleWithDocumentName];
    }];
    if ([UD() boolForKey:N2KeyRememberFind]) {
        NSString *find = [UD() stringForKey:kFindTextKey], *replace = [UD() stringForKey:kReplaceTextKey];
        if (find.length || replace.length) { N2FindPanel.shared.findString = find; N2FindPanel.shared.replaceString = replace; }
    }
}
