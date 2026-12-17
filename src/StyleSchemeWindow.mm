// 格式 → 自訂語法配置…（對應 Windows 版「自訂配置」）
// 左邊是語言與樣式清單，右邊編輯樣式字串或關聯副檔名；「預覽」套用到目前開啟的文件，按「確定」才儲存
#import "EditorExtras.h"
#import "Document.h"
#import "Localization.h"
#import "N2Common.h"
#import "Settings.h"
#import "SyntaxStyles.h"
#import "TextEncoding.h"
#include "StyleSchemeCore.h"

using SchemeStyle = xs::scheme::Style;   // Carbon 也有 Style

@interface N2SchemeNode : NSObject
@property (nonatomic, copy) NSString *langID, *key, *title;   // key 為 nil：語言本身
@property (nonatomic, strong) NSArray<N2SchemeNode *> *children;
@end
@implementation N2SchemeNode
@end

@interface N2StyleSchemeWindow : NSWindowController <NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate, NSWindowDelegate>
@end

@implementation N2StyleSchemeWindow {
    NSOutlineView *_list;
    NSArray<N2SchemeNode *> *_nodes;
    NSTextField *_title, *_caption, *_value, *_sample;
    NSButton *_fore, *_back, *_font, *_bold, *_italic, *_underline, *_reset;
    NSMutableDictionary *_styles, *_extensions;
    NSMutableDictionary<NSString *, NSArray *> *_fonts;   // "Default Style"／"2nd Default Style" → @[字型, 大小]
    N2SchemeNode *_current;
    BOOL _pickingBack, _previewing;
}

+ (N2StyleSchemeWindow *)shared {
    static N2StyleSchemeWindow *w;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ w = [N2StyleSchemeWindow new]; });
    return w;
}

- (instancetype)init {
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 780, 470)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
    win.title = N2L(@"自訂語法配置");
    if ((self = [super initWithWindow:win])) {
        win.delegate = self;
        [self build];
        [win center];
    }
    return self;
}

- (NSTextField *)label:(NSString *)s frame:(NSRect)r size:(CGFloat)size {
    NSTextField *l = [NSTextField wrappingLabelWithString:s];
    l.frame = r;
    l.font = [NSFont systemFontOfSize:size];
    [self.window.contentView addSubview:l];
    return l;
}
- (NSButton *)button:(NSString *)title at:(NSPoint)p width:(CGFloat)w action:(SEL)a {
    NSButton *b = [NSButton buttonWithTitle:N2L(title) target:self action:a];
    b.frame = NSMakeRect(p.x, p.y, w, 30);
    [self.window.contentView addSubview:b];
    return b;
}

- (void)build {
    NSView *v = self.window.contentView;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(16, 56, 270, 398)];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    _list = [NSOutlineView new];
    _list.headerView = nil;
    _list.dataSource = self; _list.delegate = self;
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"t"];
    c.width = 240; c.editable = NO;
    [_list addTableColumn:c];
    _list.outlineTableColumn = c;
    scroll.documentView = _list;
    [v addSubview:scroll];

    _title = [self label:@"" frame:NSMakeRect(304, 424, 460, 26) size:17];
    _title.font = [NSFont boldSystemFontOfSize:17];
    _sample = [self label:@"AaBbCc 123 中文 あいう" frame:NSMakeRect(304, 372, 460, 40) size:15];
    _sample.drawsBackground = YES;
    _sample.selectable = NO;
    _caption = [self label:@"" frame:NSMakeRect(304, 344, 460, 18) size:13];
    _value = [[NSTextField alloc] initWithFrame:NSMakeRect(304, 316, 460, 24)];
    _value.cell.scrollable = YES;
    _value.usesSingleLineMode = YES;
    _value.delegate = self;
    [v addSubview:_value];

    _fore = [self button:@"前景色…" at:NSMakePoint(298, 280) width:116 action:@selector(pickFore:)];
    _back = [self button:@"背景色…" at:NSMakePoint(414, 280) width:116 action:@selector(pickBack:)];
    _font = [self button:@"字型…" at:NSMakePoint(530, 280) width:116 action:@selector(pickFont:)];
    _reset = [self button:@"重設" at:NSMakePoint(646, 280) width:124 action:@selector(resetCurrent:)];
    CGFloat x = 304;
    NSButton *__strong *slots[] = {&_bold, &_italic, &_underline};
    NSArray *titles = @[@"粗體", @"斜體", @"底線"];
    for (int i = 0; i < 3; i++) {
        NSButton *b = [NSButton checkboxWithTitle:N2L(titles[(NSUInteger)i]) target:self action:@selector(toggleTrait:)];
        b.frame = NSMakeRect(x, 254, 150, 20);
        x += 152;
        [v addSubview:b];
        *slots[i] = b;
    }
    NSTextField *info = [self label:[NSString stringWithFormat:@"%@\n\n%@\nfont:Name; size:nn; bold; italic; underline; fore:#FFFFFF; back:#BBBBBB; eolfilled; alpha:nn\n\n%@",
        N2L(@"副檔名之間以 ; 分隔。"), N2L(@"樣式格式："), N2L(@"「預覽」會先套用到目前開啟的文件，按「確定」才會儲存。")] frame:NSMakeRect(304, 100, 460, 140) size:11];
    info.textColor = NSColor.secondaryLabelColor;

    [self button:@"匯入…" at:NSMakePoint(298, 56) width:110 action:@selector(importScheme:)];
    [self button:@"匯出…" at:NSMakePoint(408, 56) width:110 action:@selector(exportScheme:)];
    [self button:@"全部重設" at:NSMakePoint(518, 56) width:126 action:@selector(resetAll:)];
    [self button:@"預覽" at:NSMakePoint(644, 56) width:126 action:@selector(preview:)];
    [self button:@"取消" at:NSMakePoint(538, 12) width:116 action:@selector(cancelScheme:)].keyEquivalent = @"\033";
    [self button:@"確定" at:NSMakePoint(654, 12) width:116 action:@selector(acceptScheme:)].keyEquivalent = @"\r";

    NSMutableArray *nodes = [NSMutableArray array];
    for (NSString *langID in N2SyntaxLanguageIDs()) {
        N2SchemeNode *lang = [N2SchemeNode new];
        lang.langID = langID;
        lang.title = [langID isEqualToString:@"text"] ? N2L(@"純文字與預設配置") : N2L(N2SyntaxDisplayName(langID));
        NSMutableArray *children = [NSMutableArray array];
        for (NSArray *g in N2SchemeGroups(langID)) {
            N2SchemeNode *n = [N2SchemeNode new];
            n.langID = langID; n.key = g[0]; n.title = g[1];
            [children addObject:n];
        }
        lang.children = children;
        [nodes addObject:lang];
    }
    _nodes = nodes;
}

- (void)begin {
    if (self.window.isVisible) { [self.window makeKeyAndOrderFront:nil]; return; }
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    _styles = [([ud dictionaryForKey:N2KeySyntaxStyles] ?: @{}) mutableCopy];
    _extensions = [([ud dictionaryForKey:N2KeySyntaxExtensions] ?: @{}) mutableCopy];
    _fonts = [@{@"Default Style": @[[ud stringForKey:N2KeyFontName] ?: @"Menlo", @([ud doubleForKey:N2KeyFontSize])],
                @"2nd Default Style": @[[ud stringForKey:N2KeyFontName2] ?: @"Courier New", @([ud doubleForKey:N2KeyFontSize2])]} mutableCopy];
    _previewing = NO;
    _current = nil;
    [_list reloadData];
    [self showWindow:nil];
    // 先展開目前文件的語言
    NSString *lang = @"text";
    for (NSWindow *w in NSApp.orderedWindows) if ([w.windowController isKindOfClass:EditorWindowController.class]) {
        lang = ((EditorWindowController *)w.windowController).doc.effectiveLanguageID ?: lang;
        break;
    }
    for (N2SchemeNode *n in _nodes) if ([n.langID isEqualToString:lang]) {
        [_list expandItem:n];
        [_list selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)[_list rowForItem:n]] byExtendingSelection:NO];
        [_list scrollRowToVisible:[_list rowForItem:n]];
    }
}

#pragma mark 清單

- (NSInteger)outlineView:(NSOutlineView *)o numberOfChildrenOfItem:(N2SchemeNode *)n { return (NSInteger)(n ? n.children : _nodes).count; }
- (id)outlineView:(NSOutlineView *)o child:(NSInteger)i ofItem:(N2SchemeNode *)n { return (n ? n.children : _nodes)[(NSUInteger)i]; }
- (BOOL)outlineView:(NSOutlineView *)o isItemExpandable:(N2SchemeNode *)n { return n.children.count > 0; }
- (id)outlineView:(NSOutlineView *)o objectValueForTableColumn:(NSTableColumn *)c byItem:(N2SchemeNode *)n { return n.title; }
- (void)outlineViewSelectionDidChange:(NSNotification *)note {
    _current = _list.selectedRow >= 0 ? [_list itemAtRow:_list.selectedRow] : nil;
    [self show];
}

#pragma mark 目前項目

- (NSString *)currentText {
    if (!_current) return @"";
    if (!_current.key) return _extensions[_current.langID] ?: N2SchemeDefaultExtensions(_current.langID);
    NSString *text = _styles[_current.langID][_current.key] ?: N2SchemeDefault(_current.langID, _current.key);
    if (NSArray *f = [self currentFont]) {   // 預設樣式：字型與大小存在字型設定，顯示時合在一起
        SchemeStyle s = xs::scheme::parse(text.UTF8String);
        s.font = N2ToUTF8(f[0]);
        s.size = N2ToUTF8([NSString stringWithFormat:@"%g", [f[1] doubleValue]]);
        return N2FromUTF8(xs::scheme::format(s));
    }
    return text;
}
- (NSArray *)currentFont { return [_current.langID isEqualToString:@"text"] && _current.key ? _fonts[_current.key] : nil; }

- (void)store:(NSString *)text {
    if (!_current) return;
    if (!_current.key) {
        NSString *list = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!list.length || [list isEqualToString:N2SchemeDefaultExtensions(_current.langID)]) [_extensions removeObjectForKey:_current.langID];
        else _extensions[_current.langID] = list;
        return;
    }
    SchemeStyle s = xs::scheme::parse(N2ToUTF8(text));
    if ([self currentFont]) {
        const double size = xs::scheme::resolveSize(s.size, [_fonts[_current.key][1] doubleValue]);
        _fonts[_current.key] = @[s.font.empty() ? _fonts[_current.key][0] : N2FromUTF8(s.font), @(size)];
        s.font.clear(); s.size.clear();
    }
    NSString *clean = N2FromUTF8(xs::scheme::format(s));
    NSMutableDictionary *mine = [_styles[_current.langID] mutableCopy] ?: [NSMutableDictionary dictionary];
    if ([clean isEqualToString:N2SchemeDefault(_current.langID, _current.key)]) [mine removeObjectForKey:_current.key];
    else mine[_current.key] = clean;
    if (mine.count) _styles[_current.langID] = mine; else [_styles removeObjectForKey:_current.langID];
}

static NSColor *Color(long c) {
    return [NSColor colorWithSRGBRed:(c & 0xFF) / 255.0 green:((c >> 8) & 0xFF) / 255.0 blue:((c >> 16) & 0xFF) / 255.0 alpha:1];
}

- (SchemeStyle)parsed { return xs::scheme::parse(N2ToUTF8(_value.stringValue)); }

- (void)show {
    _value.stringValue = [self currentText];
    [self refreshControls];
}

- (void)refreshControls {
    const BOOL style = _current.key != nil;
    _title.stringValue = _current.title ?: @"";
    _caption.stringValue = !_current ? @"" : style ? N2L(@"樣式設定：") : N2L(@"關聯副檔名：");
    _value.enabled = _reset.enabled = _current != nil;
    for (NSButton *b in @[_fore, _back, _font, _bold, _italic, _underline]) b.enabled = style;
    const SchemeStyle s = style ? [self parsed] : SchemeStyle{};
    _bold.state = s.bold; _italic.state = s.italic; _underline.state = s.underline;
    // 範例文字
    const double base = N2Settings.fontSize;
    NSFont *f = s.font.empty() ? nil : [NSFont fontWithName:N2FromUTF8(s.font) size:xs::scheme::resolveSize(s.size, base)];
    if (!f && !s.font.empty()) f = [NSFontManager.sharedFontManager fontWithFamily:N2FromUTF8(s.font) traits:0 weight:5 size:xs::scheme::resolveSize(s.size, base)];
    if (!f) f = [NSFont fontWithName:N2Settings.fontName size:xs::scheme::resolveSize(s.size, base)] ?: [NSFont userFixedPitchFontOfSize:13];
    NSFontTraitMask traits = (s.bold ? NSBoldFontMask : 0) | (s.italic ? NSItalicFontMask : 0);
    if (traits) f = [NSFontManager.sharedFontManager convertFont:f toHaveTrait:traits];
    NSMutableDictionary *a = [@{NSFontAttributeName: f, NSForegroundColorAttributeName: Color(s.fore.value_or(0))} mutableCopy];
    if (s.underline) a[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    _sample.attributedStringValue = [[NSAttributedString alloc] initWithString:@" AaBbCc 123 中文 あいう" attributes:a];
    _sample.backgroundColor = Color(s.back.value_or(0xFFFFFF));
    _sample.hidden = !style;
}

- (void)controlTextDidChange:(NSNotification *)n { [self store:_value.stringValue]; [self refreshControls]; }

- (void)change:(void (^)(SchemeStyle &s))edit {
    if (!_current.key) return;
    SchemeStyle s = [self parsed];
    edit(s);
    _value.stringValue = N2FromUTF8(xs::scheme::format(s));
    [self store:_value.stringValue];
    [self refreshControls];
}

- (void)toggleTrait:(NSButton *)b {
    const bool on = b.state == NSControlStateValueOn;
    [self change:^(SchemeStyle &s) { if (b == self->_bold) s.bold = on; else if (b == self->_italic) s.italic = on; else s.underline = on; }];
}

- (void)pickColor:(BOOL)back {
    _pickingBack = back;
    const SchemeStyle s = [self parsed];
    NSColorPanel *p = NSColorPanel.sharedColorPanel;
    p.target = nil;
    p.showsAlpha = NO;
    p.color = Color(back ? s.back.value_or(0xFFFFFF) : s.fore.value_or(0));
    p.target = self;
    p.action = @selector(colorPicked:);
    [p orderFront:nil];
}
- (void)pickFore:(id)sender { [self pickColor:NO]; }
- (void)pickBack:(id)sender { [self pickColor:YES]; }
- (void)colorPicked:(NSColorPanel *)p {
    NSColor *c = [p.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!c) return;
    const long v = lround(c.redComponent * 255) | (lround(c.greenComponent * 255) << 8) | (lround(c.blueComponent * 255) << 16);
    [self change:^(SchemeStyle &s) { if (self->_pickingBack) s.back = v; else s.fore = v; }];
}

- (NSFont *)pickerFont {
    const SchemeStyle s = [self parsed];
    return [NSFont fontWithName:s.font.empty() ? N2Settings.fontName : N2FromUTF8(s.font) size:xs::scheme::resolveSize(s.size, N2Settings.fontSize)]
        ?: N2Settings.editorFont;
}
- (void)pickFont:(id)sender {
    NSFontManager *fm = NSFontManager.sharedFontManager;
    fm.target = self;
    fm.action = @selector(schemeFontPicked:);
    [fm setSelectedFont:[self pickerFont] isMultiple:NO];
    [fm orderFrontFontPanel:self];
}
- (void)schemeFontPicked:(NSFontManager *)fm {
    NSFont *f = [fm convertFont:[self pickerFont]];
    if (!f) return;
    [self change:^(SchemeStyle &s) { s.font = N2ToUTF8(f.fontName); s.size = N2ToUTF8([NSString stringWithFormat:@"%g", f.pointSize]); }];
}

- (void)resetCurrent:(id)sender {
    if (!_current) return;
    if (!_current.key) [_extensions removeObjectForKey:_current.langID];
    else {
        if ([self currentFont]) _fonts[_current.key] = @[[_current.key hasPrefix:@"2nd"] ? @"Courier New" : @"Menlo", @13.0];
        NSMutableDictionary *mine = [_styles[_current.langID] mutableCopy];
        [mine removeObjectForKey:_current.key];
        if (mine.count) _styles[_current.langID] = mine; else [_styles removeObjectForKey:_current.langID];
    }
    [self show];
}
- (void)resetAll:(id)sender {
    NSAlert *a = [NSAlert new];
    a.messageText = N2L(@"要把所有語言的配色與副檔名都恢復成預設值嗎？");
    [a addButtonWithTitle:N2L(@"全部重設")];
    [a addButtonWithTitle:N2L(@"取消")];
    [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r != NSAlertFirstButtonReturn) return;
        [self->_styles removeAllObjects];
        [self->_extensions removeAllObjects];
        [self show];
    }];
}

#pragma mark 匯入、匯出

- (void)exportScheme:(id)sender {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.nameFieldStringValue = @"Notepad2XS-styles.ini";
    [p beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        NSError *e = nil;
        if (![[self schemeText] writeToURL:p.URL atomically:YES encoding:NSUTF8StringEncoding error:&e]) [self presentError:e];
    }];
}
// 匯出時把字型設定合併進兩組「預設樣式」
- (NSString *)schemeText {
    NSMutableDictionary *styles = [_styles mutableCopy], *base = [_styles[@"text"] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *key in _fonts) {
        SchemeStyle s = xs::scheme::parse(N2ToUTF8(base[key] ?: N2SchemeDefault(@"text", key)));
        s.font = N2ToUTF8(_fonts[key][0]);
        s.size = N2ToUTF8([NSString stringWithFormat:@"%g", [_fonts[key][1] doubleValue]]);
        base[key] = N2FromUTF8(xs::scheme::format(s));
    }
    styles[@"text"] = base;
    return N2SchemeExport(styles, _extensions);
}
- (void)importScheme:(id)sender {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    [p beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r == NSModalResponseOK) [self importFile:p.URL];
    }];
}
- (void)importFile:(NSURL *)url {
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    NSData *raw = size.longLongValue < 4 << 20 ? [NSData dataWithContentsOfURL:url] : nil;
    N2Encoding enc = N2EncodingUTF8;
    NSData *utf8 = raw ? N2DecodeToUTF8(raw, &enc, YES) : nil;
    NSString *text = utf8 ? [[NSString alloc] initWithData:utf8 encoding:NSUTF8StringEncoding] : nil;
    const NSInteger n = text ? N2SchemeImport(text, _styles, _extensions) : 0;
    // 預設樣式的字型拆出來放進字型設定；這台 Mac 沒有的字型（例如 Lucida Console）維持原本的
    NSMutableDictionary *base = [_styles[@"text"] mutableCopy];
    for (NSString *key in _fonts.allKeys) if (NSString *t = base[key]) {
        SchemeStyle s = xs::scheme::parse(N2ToUTF8(t));
        NSString *name = N2FromUTF8(s.font);
        const BOOL known = name.length && ([NSFont fontWithName:name size:13] || [NSFontManager.sharedFontManager.availableFontFamilies containsObject:name]);
        _fonts[key] = @[known ? name : _fonts[key][0], @(xs::scheme::resolveSize(s.size, [_fonts[key][1] doubleValue]))];
        s.font.clear(); s.size.clear();
        base[key] = N2FromUTF8(xs::scheme::format(s));
    }
    if (base) _styles[@"text"] = base;
    NSAlert *a = [NSAlert new];
    a.messageText = n ? [NSString stringWithFormat:N2L(@"已匯入 %ld 個樣式。"), (long)n] : N2L(@"這個檔案裡沒有可用的語法配色。");
    [a beginSheetModalForWindow:self.window completionHandler:nil];
    [self show];
}

#pragma mark 預覽與套用

- (void)restyle {
    [NSNotificationCenter.defaultCenter postNotificationName:N2SettingsChangedNotification object:nil
        userInfo:@{N2SettingsChangedKeys: [NSSet setWithObject:N2KeySyntaxStyles]}];
}
- (void)preview:(id)sender {
    _previewing = YES;
    N2SchemeSetPreview([_styles copy], [_extensions copy]);
    [self restyle];
}
- (void)acceptScheme:(id)sender {
    [self.window makeFirstResponder:nil];
    N2SchemeSetPreview(nil, nil);
    _previewing = NO;
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    [ud setObject:_styles forKey:N2KeySyntaxStyles];
    [ud setObject:_extensions forKey:N2KeySyntaxExtensions];
    [ud setObject:_fonts[@"Default Style"][0] forKey:N2KeyFontName];
    [ud setObject:_fonts[@"Default Style"][1] forKey:N2KeyFontSize];
    [ud setObject:_fonts[@"2nd Default Style"][0] forKey:N2KeyFontName2];
    [ud setObject:_fonts[@"2nd Default Style"][1] forKey:N2KeyFontSize2];
    [self restyle];
    [self.window close];
}
- (void)cancelScheme:(id)sender { [self.window close]; }
- (void)windowWillClose:(NSNotification *)n {
    NSColorPanel *p = NSColorPanel.sharedColorPanel;
    p.target = nil;
    if (p.isVisible) [p close];
    if (NSFontManager.sharedFontManager.target == self) { NSFontManager.sharedFontManager.target = nil; [[NSFontManager.sharedFontManager fontPanel:NO] close]; }
    if (_previewing) { _previewing = NO; N2SchemeSetPreview(nil, nil); [self restyle]; }
}
@end

void N2ShowStyleSchemeWindow(void) { [N2StyleSchemeWindow.shared begin]; }
