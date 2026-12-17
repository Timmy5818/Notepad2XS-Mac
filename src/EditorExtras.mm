// 補齊 Windows 版「檔案／編輯／檢視／插入／格式／工具」選單中的進階指令：
// 剪貼簿進階、搜尋與定位進階、括號與引號、同時編輯相同文字、大綱、對齊行、插入標籤與隨機數字、
// 數學運算式即時計算、唯讀屬性、重新命名、同資料夾前後檔案、我的最愛、外部工具、檔案變更通知、視窗標題與 Esc 功能
#import "EditorExtras.h"
#import "ArchiveEdit.h"
#import "Document.h"
#import "FindPanel.h"
#import "Localization.h"
#import "N2Common.h"
#import "ScintillaView.h"
#import "Settings.h"
#import "SyntaxStyles.h"
#include "EditorExtrasCore.h"
#include "ExecuteCore.h"
#include "SciLexer.h"
#include <string>
#include <vector>

extern int N2LineNumberStart;   // Scintilla MarginView：第一行顯示的行號（預設 1）

static NSUserDefaults *UD(void) { return NSUserDefaults.standardUserDefaults; }
static BOOL IsWordByte(int c) { return c >= 0x80 || isalnum(c) || c == '_'; }

@interface EditorWindowController (CommandsPrivate)
- (BOOL)requireSimpleSelection;
- (void)replaceFrom:(sptr_t)a to:(sptr_t)b with:(const std::string &)text select:(BOOL)select;
- (std::string)rangeText:(sptr_t)a to:(sptr_t)b;
- (void)runForm:(NSString *)title info:(NSString *)info accessory:(NSView *)view first:(NSView *)first ok:(void (^)(void))ok;
@end

@implementation EditorWindowController (Extras)

#pragma mark - 剪貼簿進階

static void SetClipboard(NSString *s) {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:s ?: @"" forType:NSPasteboardTypeString];
}

- (IBAction)copyAllText:(id)sender { SetClipboard(N2FromUTF8(std::string((const char *)self.textAsUTF8.bytes, self.textAsUTF8.length))); }

// 附加複製：把選取的文字（沒有選取時為整份文件）接在剪貼簿現有文字後面
- (IBAction)copyAppend:(id)sender {
    NSString *add = self.selectedText;
    if (!add.length) add = N2FromUTF8([self rangeText:0 to:[self send:SCI_GETLENGTH]]);
    if (!add.length) { NSBeep(); return; }
    NSString *old = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
    SetClipboard(old.length ? [NSString stringWithFormat:@"%@\n%@", old, add] : add);
}

// 交換選取內容與剪貼簿；沒有選取時貼上並清空剪貼簿
- (IBAction)swapClipboard:(id)sender {
    if ([self rejectIfReadOnly] || ![self requireSimpleSelection]) return;
    NSString *clip = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString], *sel = self.selectedText;
    if (!clip.length && !sel.length) { NSBeep(); return; }
    [self replaceFrom:[self send:SCI_GETSELECTIONSTART] to:[self send:SCI_GETSELECTIONEND]
                 with:xs::extras::convertEol(N2ToUTF8(clip), (int)[self send:SCI_GETEOLMODE]) select:YES];
    if (sel.length) SetClipboard(sel); else [NSPasteboard.generalPasteboard clearContents];
}

- (IBAction)clearClipboard:(id)sender { [NSPasteboard.generalPasteboard clearContents]; }

#pragma mark - 搜尋與定位進階

// 移至上次變更處：復原再重做一次，游標就會停在最後修改的位置
- (IBAction)goToLastChange:(id)sender {
    if (![self send:SCI_CANUNDO]) { NSBeep(); return; }
    [self send:SCI_UNDO];
    [self send:SCI_REDO];
    [self send:SCI_SCROLLCARET];
}

- (IBAction)replaceNextText:(id)sender { [N2FindPanel.shared replaceNext]; }

- (IBAction)insertReplacementText:(id)sender {
    if ([self rejectIfReadOnly]) return;
    std::string s = N2ToUTF8(N2FindPanel.shared.replaceString);
    [self send:SCI_REPLACESEL w:0 l:(sptr_t)s.c_str()];
}

// 游標所在（或其後第一個）的單字；找不到回傳 NO
- (BOOL)selectWordAtCaret {
    if ([self send:SCI_GETSELECTIONEND] > [self send:SCI_GETSELECTIONSTART]) return YES;
    sptr_t pos = [self send:SCI_GETCURRENTPOS], len = [self send:SCI_GETLENGTH];
    sptr_t a = [self send:SCI_WORDSTARTPOSITION w:pos l:1], b = [self send:SCI_WORDENDPOSITION w:pos l:1];
    if (a == b) {
        sptr_t p = pos, limit = MIN(len, pos + 256);
        while (p < limit && !IsWordByte((int)(unsigned char)[self send:SCI_GETCHARAT w:p])) p = [self send:SCI_POSITIONAFTER w:p];
        if (p >= limit) return NO;
        a = p; b = [self send:SCI_WORDENDPOSITION w:p l:1];
    }
    if (a >= b) return NO;
    [self send:SCI_SETSEL w:a l:b];
    return YES;
}

- (void)findWord:(BOOL)forward {
    if (![self selectWordAtCaret]) { NSBeep(); return; }
    if ([self findString:self.selectedText options:N2FindMatchCase | N2FindWholeWord | N2FindWrap forward:forward] == N2FindNotFound) NSBeep();
}
- (IBAction)findNextWord:(id)sender { [self findWord:YES]; }
- (IBAction)findPreviousWord:(id)sender { [self findWord:NO]; }

// 選取至下一個／上一個符合項目：從目前選取的起點一路選到找到的文字
- (void)selectToMatch:(BOOL)forward {
    NSString *text = N2FindPanel.shared.findString;
    if (!text.length) { NSBeep(); return; }
    sptr_t a = [self send:SCI_GETSELECTIONSTART], b = [self send:SCI_GETSELECTIONEND];
    N2FindOptions o = N2FindPanel.shared.options & ~N2FindWrap;
    N2FindResult r = [self findString:text options:o forward:forward];
    if (r != N2FindFound) { NSBeep(); return; }
    sptr_t fa = [self send:SCI_GETSELECTIONSTART], fb = [self send:SCI_GETSELECTIONEND];
    if (forward) [self send:SCI_SETSEL w:a l:fb]; else [self send:SCI_SETSEL w:b l:fa];
}
- (IBAction)selectToNextMatch:(id)sender { [self selectToMatch:YES]; }
- (IBAction)selectToPreviousMatch:(id)sender { [self selectToMatch:NO]; }

// 游標前後的括號位置；-1 代表沒有
- (sptr_t)braceAtCaret {
    sptr_t pos = [self send:SCI_GETCURRENTPOS];
    for (sptr_t p : {pos, pos - 1}) {
        if (p < 0) continue;
        int c = (int)[self send:SCI_GETCHARAT w:p];
        if (c && strchr("()[]{}<>", c)) return p;
    }
    return -1;
}

- (void)matchBraceSelecting:(BOOL)select {
    sptr_t from = [self braceAtCaret], to = from < 0 ? -1 : [self send:SCI_BRACEMATCH w:from l:0];
    if (to < 0) { NSBeep(); return; }
    sptr_t lo = MIN(from, to), hi = MAX(from, to);
    if (select) [self send:SCI_SETSEL w:from < to ? lo : hi + 1 l:from < to ? hi + 1 : lo];
    else [self send:SCI_GOTOPOS w:to > from ? to + 1 : to];   // 停在括號外側，再按一次可以跳回來
    [self send:SCI_SCROLLCARET];
}
- (IBAction)findMatchingBrace:(id)sender { [self matchBraceSelecting:NO]; }
- (IBAction)selectToMatchingBrace:(id)sender { [self matchBraceSelecting:YES]; }

#pragma mark - 括號與引號

- (IBAction)embraceSelection:(id)sender {
    if ([self rejectIfReadOnly] || ![self requireSimpleSelection]) return;
    sptr_t a = [self send:SCI_GETSELECTIONSTART], b = [self send:SCI_GETSELECTIONEND];
    [self replaceFrom:a to:b with:"(" + [self rangeText:a to:b] + ")" select:NO];
    [self send:SCI_SETSEL w:a + 1 l:b + 1];
}

// 移除包住游標的一對括號或引號（往前最多找 1024 個位元組）
- (void)unwrap:(BOOL)quotes {
    if ([self rejectIfReadOnly]) return;
    sptr_t pos = [self send:SCI_GETCURRENTPOS], len = [self send:SCI_GETLENGTH];
    sptr_t lo = MAX((sptr_t)0, pos - 1024), hi = MIN(len, pos + 65536);
    auto pair = xs::extras::enclosingPair([self rangeText:lo to:hi], (size_t)(pos - lo), quotes);
    if (!pair) { NSBeep(); return; }
    sptr_t a = lo + (sptr_t)pair->first, b = lo + (sptr_t)pair->second;
    [self send:SCI_BEGINUNDOACTION];
    [self send:SCI_DELETERANGE w:b l:1];
    [self send:SCI_DELETERANGE w:a l:1];
    [self send:SCI_SETSEL w:a l:b - 1];
    [self send:SCI_ENDUNDOACTION];
}
- (IBAction)unwrapBrackets:(id)sender { [self unwrap:NO]; }
- (IBAction)unwrapQuotes:(id)sender { [self unwrap:YES]; }

#pragma mark - 同時編輯相同文字（Scintilla 多重選取：直接輸入會同時修改每一處，按 Esc 或點一下結束）

- (void)editOccurrencesFrom:(sptr_t)from to:(sptr_t)to wholeWord:(BOOL)wholeWord {
    if ([self rejectIfReadOnly]) return;
    if (![self selectWordAtCaret]) { NSBeep(); return; }
    sptr_t a = [self send:SCI_GETSELECTIONSTART], b = [self send:SCI_GETSELECTIONEND];
    std::string needle = [self rangeText:a to:b];
    // 選取的不是完整單字時，當成一般文字尋找
    if (wholeWord) for (unsigned char c : needle) if (!IsWordByte(c)) wholeWord = NO;
    if (wholeWord && ([self send:SCI_WORDSTARTPOSITION w:a l:1] != a || [self send:SCI_WORDENDPOSITION w:b l:1] != b)) wholeWord = NO;
    [self send:SCI_SETSEARCHFLAGS w:SCFIND_MATCHCASE | (wholeWord ? SCFIND_WHOLEWORD : 0)];
    std::vector<std::pair<sptr_t, sptr_t>> found;
    for (sptr_t p = from; p < to && found.size() < 10000;) {
        [self send:SCI_SETTARGETSTART w:p];
        [self send:SCI_SETTARGETEND w:to];
        sptr_t f = [self send:SCI_SEARCHINTARGET w:needle.size() l:(sptr_t)needle.data()];
        if (f < 0) break;
        if (f != a) found.push_back({f, f + (sptr_t)needle.size()});
        p = f + (sptr_t)needle.size();
    }
    [self send:SCI_SETSELECTION w:b l:a];
    for (auto &r : found) [self send:SCI_ADDSELECTION w:r.second l:r.first];
    if (!found.empty()) [self send:SCI_SETMAINSELECTION w:0];
    [self send:SCI_SETMULTIPASTE w:SC_MULTIPASTE_EACH];
    [self updateStatus];
}
// 「在整份文件中編輯單字」關閉時，只修改畫面上看得到的行
- (void)editVisibleOrAll:(BOOL)wholeWord {
    sptr_t from = 0, to = [self send:SCI_GETLENGTH];
    if (![UD() boolForKey:N2KeyEditWholeDocument]) {
        sptr_t top = [self send:SCI_GETFIRSTVISIBLELINE];
        from = [self send:SCI_POSITIONFROMLINE w:[self send:SCI_DOCLINEFROMVISIBLE w:top]];
        to = [self send:SCI_GETLINEENDPOSITION w:[self send:SCI_DOCLINEFROMVISIBLE w:top + [self send:SCI_LINESONSCREEN] - 1]];
    }
    [self editOccurrencesFrom:from to:to wholeWord:wholeWord];
}
- (IBAction)editOccurrences:(id)sender { [self editVisibleOrAll:YES]; }
- (IBAction)editOccurrencesAnywhere:(id)sender { [self editVisibleOrAll:NO]; }
- (IBAction)toggleEditWholeDocument:(id)sender { [UD() setBool:![UD() boolForKey:N2KeyEditWholeDocument] forKey:N2KeyEditWholeDocument]; }
- (IBAction)editOccurrencesInLine:(id)sender {
    sptr_t line = [self send:SCI_LINEFROMPOSITION w:[self send:SCI_GETCURRENTPOS]];
    [self editOccurrencesFrom:[self send:SCI_POSITIONFROMLINE w:line] to:[self send:SCI_GETLINEENDPOSITION w:line] wholeWord:YES];
}

#pragma mark - 檢視

// 起始行號：所有視窗共用，只在這次執行期間有效（與 Windows 版相同不保存）
- (IBAction)setStartingLineNumber:(id)sender {
    NSTextField *f = [NSTextField textFieldWithString:[NSString stringWithFormat:@"%d", N2LineNumberStart]];
    f.frame = NSMakeRect(0, 0, 160, 24);
    [self runForm:N2L(@"起始行號…") info:nil accessory:f first:f ok:^{
        NSInteger n = f.integerValue;
        if (n < 0 || n > 10000000) { NSBeep(); return; }
        N2LineNumberStart = (int)n;
        [NSNotificationCenter.defaultCenter postNotificationName:N2SettingsChangedNotification object:nil
            userInfo:@{N2SettingsChangedKeys: [NSSet setWithObject:N2KeyLineNumbers]}];
    }];
}

- (IBAction)setHighlightMode:(NSMenuItem *)sender {
    if (sender.tag == N2HighlightOff) N2Settings.highlightSelection = NO;
    else {
        [UD() setInteger:sender.tag forKey:N2KeyHighlightMode];
        N2Settings.highlightSelection = YES;
    }
}

- (IBAction)toggleTransparency:(id)sender { self.window.alphaValue = self.window.alphaValue < 1 ? 1 : 0.75; }

// 折疊層級需要語法分析的 fold 屬性：沒開啟折疊邊界時暫時打開
- (void)withFoldLevels:(void (^)(void))work {
    BOOL temporary = !([self send:SCI_GETAUTOMATICFOLD] & SC_AUTOMATICFOLD_CLICK);
    if (temporary) { [self send:SCI_SETPROPERTY w:(uptr_t)"fold" l:(sptr_t)"1"]; [self send:SCI_COLOURISE w:0 l:-1]; }
    work();
    if (temporary) { [self send:SCI_SETPROPERTY w:(uptr_t)"fold" l:(sptr_t)"0"]; [self send:SCI_COLOURISE w:0 l:-1]; }
}

- (std::vector<sptr_t>)foldParents {
    __block std::vector<sptr_t> lines;
    [self withFoldLevels:^{
        sptr_t line = [self send:SCI_LINEFROMPOSITION w:[self send:SCI_GETCURRENTPOS]];
        while ((line = [self send:SCI_GETFOLDPARENT w:line]) >= 0) lines.push_back(line);
    }];
    return lines;
}

- (void)goToLineStart:(sptr_t)line {
    [self send:SCI_ENSUREVISIBLEENFORCEPOLICY w:line];
    [self send:SCI_GOTOPOS w:[self send:SCI_GETLINEINDENTPOSITION w:line]];
    [self send:SCI_SCROLLCARET];
}

- (IBAction)goToParentBlock:(id)sender {
    auto lines = [self foldParents];
    if (lines.empty()) { NSBeep(); return; }
    [self goToLineStart:lines[0]];
}

// 顯示大綱：列出目前位置外層的每一層區塊，選擇後跳過去
- (IBAction)showOutline:(id)sender {
    auto lines = [self foldParents];
    if (lines.empty()) { [self showMessage:N2L(@"目前位置沒有外層區塊。") info:nil]; return; }
    NSMenu *m = [NSMenu new];
    for (auto it = lines.rbegin(); it != lines.rend(); ++it) {
        NSString *text = [N2FromUTF8([self rangeText:[self send:SCI_POSITIONFROMLINE w:*it] to:[self send:SCI_GETLINEENDPOSITION w:*it]])
                          stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (text.length > 80) text = [[text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:79].location] stringByAppendingString:@"…"];
        NSMenuItem *item = [m addItemWithTitle:[NSString stringWithFormat:@"%ld　%@", (long)*it + N2LineNumberStart, text]
                                        action:@selector(goToOutlineLine:) keyEquivalent:@""];
        item.target = self;
        item.tag = *it;
        item.indentationLevel = std::distance(lines.rbegin(), it);
    }
    sptr_t pos = [self send:SCI_GETCURRENTPOS];
    NSPoint p = NSMakePoint([self send:SCI_POINTXFROMPOSITION w:0 l:pos], [self send:SCI_POINTYFROMPOSITION w:0 l:pos] + [self send:SCI_TEXTHEIGHT w:0]);
    NSView *v = self.sci;
    if (!v.isFlipped) p.y = NSHeight(v.bounds) - p.y;
    [m popUpMenuPositioningItem:nil atLocation:p inView:v];
}
- (IBAction)goToOutlineLine:(NSMenuItem *)sender { [self goToLineStart:sender.tag]; }

#pragma mark - 插入

- (IBAction)insertRandomNumber:(id)sender {
    if ([self rejectIfReadOnly]) return;
    char s[16];
    snprintf(s, sizeof s, "%05u", arc4random_uniform(100000));
    sptr_t a = [self send:SCI_GETSELECTIONSTART];
    [self send:SCI_REPLACESEL w:0 l:(sptr_t)s];
    [self send:SCI_SETSEL w:a l:a + (sptr_t)strlen(s)];
}

- (IBAction)insertEncodingName:(id)sender {
    if ([self rejectIfReadOnly]) return;
    const char *name = "UTF-8";
    switch (self.doc.encoding) {
        case N2EncodingUTF16LE: case N2EncodingUTF16BE: name = "UTF-16"; break;
        case N2EncodingBig5: name = "big5"; break;
        case N2EncodingGB18030: name = "gb18030"; break;
        case N2EncodingShiftJIS: name = "shift_jis"; break;
        case N2EncodingWindows1252: name = "windows-1252"; break;
        default: break;
    }
    [self send:SCI_REPLACESEL w:0 l:(sptr_t)name];
}

- (IBAction)insertHtmlTag:(id)sender {
    if ([self rejectIfReadOnly] || ![self requireSimpleSelection]) return;
    NSTextField *open = [NSTextField textFieldWithString:[UD() stringForKey:@"InsertTagOpen"] ?: @"<div>"];
    open.frame = NSMakeRect(0, 0, 320, 24);
    [self runForm:N2L(@"HTML/XML 標籤…") info:N2L(@"輸入開始標籤，結尾標籤會自動產生。") accessory:open first:open ok:^{
        std::string tag = N2ToUTF8([open.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
        if (tag.empty()) return;
        if (tag.front() != '<') tag = "<" + tag;
        if (tag.back() != '>') tag += ">";
        [UD() setObject:N2FromUTF8(tag) forKey:@"InsertTagOpen"];
        std::string close = xs::extras::closingTag(tag);
        sptr_t a = [self send:SCI_GETSELECTIONSTART], b = [self send:SCI_GETSELECTIONEND];
        std::string inner = [self rangeText:a to:b];
        [self replaceFrom:a to:b with:tag + inner + close select:NO];
        [self send:SCI_SETSEL w:a + (sptr_t)tag.size() l:a + (sptr_t)(tag.size() + inner.size())];
    }];
}

// 在指定位置插入完整區塊（圖片文字畫、系統資訊）：前後補換行，一次復原；location 失效時回傳 NO
- (BOOL)insertBlock:(NSString *)text at:(sptr_t)pos modification:(NSUInteger)count selectResult:(BOOL)select {
    if (self.modificationCount != count || pos > [self send:SCI_GETLENGTH]) {
        [self showMessage:N2L(@"文件在處理期間已變更，沒有插入內容。") info:nil];
        return NO;
    }
    if ([self rejectIfReadOnly]) return NO;
    NSError *err = nil;
    std::string body = xs::extras::convertEol(N2ToUTF8(text), (int)[self send:SCI_GETEOLMODE]);
    if (!N2EncodeFromUTF8(body.data(), body.size(), self.doc.encoding, &err)) {
        [self showMessage:N2L(@"目前的文件編碼無法表示這些文字，請先將文件改為 UTF-8。") info:nil];
        return NO;
    }
    std::string eol = xs::extras::convertEol("\n", (int)[self send:SCI_GETEOLMODE]);
    sptr_t line = [self send:SCI_LINEFROMPOSITION w:pos];
    std::string before = [self send:SCI_POSITIONFROMLINE w:line] == pos ? "" : eol;
    std::string after = [self send:SCI_GETLINEENDPOSITION w:line] == pos ? "" : eol;
    std::string all = before + body + after;
    [self send:SCI_BEGINUNDOACTION];
    [self send:SCI_SETTARGETSTART w:pos];
    [self send:SCI_SETTARGETEND w:pos];
    [self send:SCI_REPLACETARGET w:all.size() l:(sptr_t)all.data()];
    [self send:SCI_ENDUNDOACTION];
    sptr_t a = pos + (sptr_t)before.size();
    if (select) [self send:SCI_SETSEL w:a + (sptr_t)body.size() l:a];
    else [self send:SCI_GOTOPOS w:a];
    [self send:SCI_SCROLLCARET];
    return YES;
}

#pragma mark - 格式：對齊行

- (IBAction)alignLines:(id)sender {
    if ([self rejectIfReadOnly] || ![self requireSimpleSelection]) return;
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 260, 26) pullsDown:NO];
    for (NSString *t in @[N2L(@"靠左對齊"), N2L(@"靠右對齊"), N2L(@"置中對齊"), N2L(@"左右對齊"), N2L(@"左右對齊（段落最後一行除外）")]) [p addItemWithTitle:N2L(t)];
    [p selectItemAtIndex:MIN(4, MAX(0, [UD() integerForKey:@"AlignMode"]))];
    [self runForm:N2L(@"對齊行…") info:N2L(@"處理選取的行；沒有選取時處理目前行。") accessory:p first:nil ok:^{
        NSInteger mode = p.indexOfSelectedItem;
        [UD() setInteger:mode forKey:@"AlignMode"];
        sptr_t selA = [self send:SCI_GETSELECTIONSTART], selB = [self send:SCI_GETSELECTIONEND];
        sptr_t first = [self send:SCI_LINEFROMPOSITION w:selA], last = [self send:SCI_LINEFROMPOSITION w:selB];
        if (last > first && [self send:SCI_POSITIONFROMLINE w:last] == selB) last--;
        std::vector<std::u16string> lines;
        for (sptr_t l = first; l <= last; l++)
            lines.push_back(N2ToU16(N2FromUTF8([self rangeText:[self send:SCI_POSITIONFROMLINE w:l] to:[self send:SCI_GETLINEENDPOSITION w:l]])));
        auto out = xs::extras::alignLines(lines, (xs::extras::Align)mode, (int)N2Settings.tabWidth, N2Settings.tabsAsSpaces);
        std::string eol = xs::extras::convertEol("\n", (int)[self send:SCI_GETEOLMODE]), text;
        for (size_t i = 0; i < out.size(); i++) { if (i) text += eol; text += N2ToUTF8(N2FromU16(out[i])); }
        [self replaceFrom:[self send:SCI_POSITIONFROMLINE w:first] to:[self send:SCI_GETLINEENDPOSITION w:last] with:text select:YES];
    }];
}

#pragma mark - 工具：計算數學運算式（結果顯示在狀態列）

- (NSString *)evaluatedExpressionForMode:(NSInteger)mode {
    if (mode == N2EvalOff || [self send:SCI_GETSELECTIONS] > 1) return nil;
    sptr_t a = [self send:SCI_GETSELECTIONSTART], b = [self send:SCI_GETSELECTIONEND];
    if (a == b && mode == N2EvalLine) {
        sptr_t line = [self send:SCI_LINEFROMPOSITION w:a];
        a = [self send:SCI_POSITIONFROMLINE w:line];
        b = [self send:SCI_GETLINEENDPOSITION w:line];
    }
    if (b <= a || b - a > 4096) return nil;
    std::string s = [self rangeText:a to:b];
    while (!s.empty() && (s.back() == '=' || isspace((unsigned char)s.back()))) s.pop_back();
    if (s.find_first_of("+-*/^%(") == std::string::npos || s.find_first_of("0123456789") == std::string::npos) return nil;   // 單純的數字或文字不計算
    auto r = N2EvaluateMath(s);
    return r ? N2FromUTF8(r->formattedAnswer) : nil;
}
- (IBAction)setEvalMode:(NSMenuItem *)sender { [UD() setInteger:sender.tag forKey:N2KeyEvalMode]; [self updateStatus]; }
- (IBAction)copyEvalResult:(id)sender {
    NSString *r = [self evaluatedExpressionForMode:N2EvalLine];
    if (r) SetClipboard(r); else NSBeep();
}

#pragma mark - 檔案

// 可以直接操作的本機檔案（壓縮檔成員、雲端文件沒有自己的本機檔案）
- (NSURL *)plainFileURL {   // 也給 EditorBehavior.mm 使用
    Document *d = self.doc;
    return d.cloud || d.archiveLink || N2IsArchiveWorkURL(d.fileURL) ? nil : d.fileURL;
}

// 唯讀：切換 Finder「已鎖定」屬性
- (IBAction)toggleFileReadOnly:(id)sender {
    NSURL *u = self.plainFileURL;
    if (!u) { NSBeep(); return; }
    NSNumber *locked = nil;
    [u removeCachedResourceValueForKey:NSURLIsUserImmutableKey];
    [u getResourceValue:&locked forKey:NSURLIsUserImmutableKey error:nil];
    NSError *e = nil;
    if (![u setResourceValue:@(!locked.boolValue) forKey:NSURLIsUserImmutableKey error:&e]) [self presentError:e];
}

- (IBAction)renameFile:(id)sender {
    NSURL *u = self.plainFileURL;
    if (!u) { NSBeep(); return; }
    NSTextField *f = [NSTextField textFieldWithString:u.lastPathComponent];
    f.frame = NSMakeRect(0, 0, 320, 24);
    [self runForm:N2L(@"重新命名…") info:nil accessory:f first:f ok:^{
        NSString *name = [f.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!name.length || [name isEqualToString:u.lastPathComponent]) return;
        if ([name containsString:@"/"] || [name hasPrefix:@"."]) { NSBeep(); return; }
        // .x60／.u2f 與圖片的副檔名決定存檔格式：不能靠改名切換
        NSURL *to = [u.URLByDeletingLastPathComponent URLByAppendingPathComponent:name];
        NSSet *special = [NSSet setWithObjects:@"x60", @"u2f", @"jpg", @"jpeg", @"png", @"webp", nil];
        NSString *oldExt = u.pathExtension.lowercaseString, *newExt = to.pathExtension.lowercaseString;
        if (![oldExt isEqualToString:newExt] && ([special containsObject:oldExt] || [special containsObject:newExt])) {
            [self showMessage:N2L(@"這個副檔名決定檔案格式，請改用「另存新檔…」。") info:nil];
            return;
        }
        NSError *e = nil;
        // 只改大小寫時目的檔就是自己，交給 moveItem 處理；其他情況同名檔案存在時 moveItem 會失敗
        if (![NSFileManager.defaultManager moveItemAtURL:u toURL:to error:&e]) { [self presentError:e]; return; }
        self.doc.fileURL = to;
        NSDate *date = nil;
        [to getResourceValue:&date forKey:NSURLContentModificationDateKey error:nil];
        if (date) self.doc.fileModificationDate = date;
        [NSDocumentController.sharedDocumentController noteNewRecentDocumentURL:to];
        [self saveBookmarks:N2BookmarkSaveNewTarget];   // 書籤跟著新檔名
        [self synchronizeWindowTitleWithDocumentName];
    }];
}

// 同資料夾的下一個／上一個檔案（依檔名排序）；目前文件沒有修改時直接取代它的分頁
- (void)openSibling:(NSInteger)step {
    NSURL *u = self.plainFileURL;
    if (!u) { NSBeep(); return; }
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    for (NSURL *x in [NSFileManager.defaultManager contentsOfDirectoryAtURL:u.URLByDeletingLastPathComponent
            includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
        NSNumber *regular = nil;
        if ([x getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] && regular.boolValue) [files addObject:x];
    }
    [files sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) { return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent]; }];
    NSInteger at = -1;
    for (NSUInteger i = 0; i < files.count; i++) if ([files[i].lastPathComponent isEqualToString:u.lastPathComponent]) at = (NSInteger)i;
    NSInteger next = at + step;
    if (at < 0 || next < 0 || next >= (NSInteger)files.count) { NSBeep(); return; }
    Document *old = self.doc;
    [NSDocumentController.sharedDocumentController openDocumentWithContentsOfURL:files[(NSUInteger)next] display:YES
        completionHandler:^(NSDocument *doc, BOOL already, NSError *e) {
        if (e) { [NSApp presentError:e]; return; }
        if (doc && doc != old && !old.isDocumentEdited) [old close];
    }];
}
- (IBAction)openNextSibling:(id)sender { [self openSibling:1]; }
- (IBAction)openPreviousSibling:(id)sender { [self openSibling:-1]; }

- (IBAction)showFileInfo:(id)sender {
    NSURL *u = self.doc.archiveLink ? self.doc.archiveLink.archiveURL : self.plainFileURL;
    NSDictionary *a = u ? [NSFileManager.defaultManager attributesOfItemAtPath:u.path error:nil] : nil;
    if (!a) { NSBeep(); return; }
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateStyle = NSDateFormatterMediumStyle; f.timeStyle = NSDateFormatterMediumStyle;
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"%@: %@\n", N2L(@"資料夾"), u.URLByDeletingLastPathComponent.path];
    [s appendFormat:@"%@: %@（%llu B）\n", N2L(@"大小"), [NSByteCountFormatter stringFromByteCount:(long long)a.fileSize countStyle:NSByteCountFormatterCountStyleFile], a.fileSize];
    [s appendFormat:@"%@: %@\n", N2L(@"建立時間"), [f stringFromDate:a.fileCreationDate] ?: @""];
    [s appendFormat:@"%@: %@\n", N2L(@"最後修改時間"), [f stringFromDate:a.fileModificationDate] ?: @""];
    [s appendFormat:@"%@: %@　%03lo", N2L(@"擁有者與權限"), a.fileOwnerAccountName ?: @"", (unsigned long)a.filePosixPermissions];
    [self showMessage:u.lastPathComponent info:s];
}

// 在桌面建立替身（對應 Windows 版「建立目前檔案的桌面捷徑」）
- (IBAction)createDesktopAlias:(id)sender {
    NSURL *u = self.plainFileURL;
    if (!u) { NSBeep(); return; }
    NSURL *desktop = [NSFileManager.defaultManager URLForDirectory:NSDesktopDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:NO error:nil];
    NSError *e = nil;
    NSData *bookmark = [u bookmarkDataWithOptions:NSURLBookmarkCreationSuitableForBookmarkFile includingResourceValuesForKeys:nil relativeToURL:nil error:&e];
    NSURL *to = [desktop URLByAppendingPathComponent:u.lastPathComponent];
    for (int i = 2; [NSFileManager.defaultManager fileExistsAtPath:to.path]; i++)
        to = [desktop URLByAppendingPathComponent:[NSString stringWithFormat:@"%@ %d", u.lastPathComponent, i]];
    if (!bookmark || ![NSURL writeBookmarkData:bookmark toURL:to options:NSURLBookmarkCreationSuitableForBookmarkFile error:&e]) [self presentError:e];
}

#pragma mark - 外部工具

- (IBAction)launchDocument:(id)sender {
    NSURL *u = self.plainFileURL;
    if (!u) { NSBeep(); return; }
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:u];
    // 預設程式就是本程式時開啟沒有意義：改讓使用者選擇
    if (!app || [app.path isEqualToString:NSBundle.mainBundle.bundlePath]) { [self openWithApplication:sender]; return; }
    [self saveBeforeRunningTool:^{ [NSWorkspace.sharedWorkspace openURL:u]; }];
}

- (IBAction)openWithApplication:(id)sender {
    NSURL *u = self.plainFileURL;
    if (!u) { NSBeep(); return; }
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.directoryURL = [NSURL fileURLWithPath:@"/Applications"];
    p.allowedFileTypes = @[@"app"];
    p.message = N2L(@"選擇要用來開啟這個檔案的程式。");
    [p beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK || !p.URL) return;
        [self saveBeforeRunningTool:^{
            [NSWorkspace.sharedWorkspace openURLs:@[u] withApplicationAtURL:p.URL configuration:[NSWorkspaceOpenConfiguration configuration]
                                completionHandler:^(NSRunningApplication *app, NSError *e) {
                if (e) dispatch_async(dispatch_get_main_queue(), ^{ [self presentError:e]; });
            }];
        }];
    }];
}

// 執行命令：用 zsh 在目前檔案的資料夾執行；$FILE 是目前檔案的路徑
- (IBAction)runCommand:(id)sender {
    NSTextField *f = [NSTextField textFieldWithString:[UD() stringForKey:@"LastRunCommand"] ?: @""];
    f.frame = NSMakeRect(0, 0, 420, 24);
    f.placeholderString = @"open \"$FILE\"";
    [self runForm:N2L(@"執行命令…") info:N2L(@"以 zsh 執行；工作資料夾是目前檔案所在位置，$FILE 代表目前檔案的路徑。") accessory:f first:f ok:^{
        NSString *cmd = f.stringValue;
        if (![cmd stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) return;
        [UD() setObject:cmd forKey:@"LastRunCommand"];
        [self saveBeforeRunningTool:^{ [self launchShellCommand:cmd]; }];
    }];
}

- (void)launchShellCommand:(NSString *)cmd {
        NSTask *t = [NSTask new];
        t.executableURL = [NSURL fileURLWithPath:@"/bin/zsh"];
        t.arguments = @[@"-c", cmd];
        NSURL *u = self.plainFileURL;
        NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
        if (u) { env[@"FILE"] = u.path; t.currentDirectoryURL = u.URLByDeletingLastPathComponent; }
        t.environment = env;
        NSPipe *pipe = [NSPipe pipe];
        t.standardError = pipe;
        t.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        t.standardInput = NSFileHandle.fileHandleWithNullDevice;
        NSError *e = nil;
        if (![t launchAndReturnError:&e]) { [self presentError:e]; return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSData *err = [pipe.fileHandleForReading readDataToEndOfFile];
            [t waitUntilExit];
            int status = t.terminationStatus;
            if (!status) return;
            NSString *text = [[NSString alloc] initWithData:err.length > 4000 ? [err subdataWithRange:NSMakeRange(0, 4000)] : err encoding:NSUTF8StringEncoding] ?: @"";
            dispatch_async(dispatch_get_main_queue(), ^{
                [self showMessage:[NSString stringWithFormat:N2L(@"命令執行失敗（代碼 %d）。"), status] info:text];
            });
        });
}

#pragma mark - 設定：自動關閉標籤、失去焦點時儲存、檔案變更通知、標題與 Esc

// 輸入「>」後補上結尾標籤（HTML／XML 文件），游標留在兩個標籤中間
- (void)autoCloseTag:(ScintillaView *)v {
    if (![UD() boolForKey:N2KeyAutoCloseTags]) return;
    sptr_t lexer = [v message:SCI_GETLEXER];
    if (lexer != SCLEX_HTML && lexer != SCLEX_XML) return;
    sptr_t pos = [v message:SCI_GETCURRENTPOS], from = MAX((sptr_t)0, pos - 512);
    std::string close = xs::extras::autoCloseTag(std::string((const char *)[v message:SCI_GETRANGEPOINTER wParam:from lParam:pos - from], (size_t)(pos - from)),
                                                 lexer == SCLEX_HTML);
    if (close.empty()) return;
    [v message:SCI_BEGINUNDOACTION];
    [v message:SCI_REPLACESEL wParam:0 lParam:(sptr_t)close.c_str()];
    [v message:SCI_SETSEL wParam:pos lParam:pos];
    [v message:SCI_ENDUNDOACTION];
}

// 只存已有檔案、不需要再詢問的文件
- (void)saveOnFocusLoss {
    Document *d = self.doc;
    if (![UD() boolForKey:N2KeySaveOnFocusLoss] || !self.plainFileURL || !d.isDocumentEdited || d.isCryptoLocked ||
        d.cryptoState == N2CryptoDecryptedManual || self.window.attachedSheet || NSApp.modalWindow) return;
    // 磁碟上的檔案被其他程式改過：不自動覆蓋，留給檔案變更通知處理
    NSDate *disk = [NSFileManager.defaultManager attributesOfItemAtPath:d.fileURL.path error:nil].fileModificationDate;
    if (!disk || (d.fileModificationDate && [disk compare:d.fileModificationDate] == NSOrderedDescending)) return;
    [d saveDocument:nil];
}

// 檔案變更通知：視窗成為作用中時比對磁碟上的修改時間
- (void)checkFileChangedOnDisk {
    NSInteger mode = self.alwaysAutoReload ? N2ChangeNotifyReload : [UD() integerForKey:N2KeyChangeNotify];
    Document *d = self.doc;
    NSURL *u = self.plainFileURL;
    if (mode == N2ChangeNotifyOff || !u || !d.fileModificationDate || self.window.attachedSheet || NSApp.modalWindow) return;
    NSDate *disk = [NSFileManager.defaultManager attributesOfItemAtPath:u.path error:nil].fileModificationDate;
    if (!disk || fabs([disk timeIntervalSinceDate:d.fileModificationDate]) < 0.001) return;
    void (^reload)(void) = ^{
        NSError *err = nil;
        if (![d revertToContentsOfURL:u ofType:d.fileType error:&err] && err) [self presentError:err];
    };
    if (mode == N2ChangeNotifyReload && !d.isDocumentEdited) { reload(); return; }
    NSAlert *a = [NSAlert new];
    a.messageText = N2L(@"檔案已被其他程式變更。要重新載入嗎？");
    a.informativeText = d.isDocumentEdited ? N2L(@"重新載入會捨棄目前未儲存的修改。") : u.path;
    [a addButtonWithTitle:N2L(@"重新載入")];
    [a addButtonWithTitle:N2L(@"取消")];
    [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r == NSAlertFirstButtonReturn) reload();
        else d.fileModificationDate = disk;   // 同一次變更不再詢問
    }];
}

- (NSString *)windowTitleForDocumentDisplayName:(NSString *)displayName {
    NSURL *u = self.plainFileURL;
    NSInteger mode = [UD() integerForKey:N2KeyTitleMode];
    if (!u || mode == N2TitleName) return [self decoratedTitle:displayName];
    NSString *folder = u.URLByDeletingLastPathComponent.path.stringByAbbreviatingWithTildeInPath;
    return [self decoratedTitle:mode == N2TitleFull ? [folder stringByAppendingPathComponent:displayName] : [NSString stringWithFormat:@"%@ [%@]", displayName, folder]];
}

// Esc：有多重選取或選取時先交給編輯區取消；回傳 YES 代表已處理
- (BOOL)handleEscape {
    NSInteger mode = [UD() integerForKey:N2KeyEscAction];
    if (mode == N2EscNone || [self send:SCI_GETSELECTIONS] > 1 || [self send:SCI_AUTOCACTIVE] || [self send:SCI_CALLTIPACTIVE]) return NO;
    if (mode == N2EscMinimize) [self.window performMiniaturize:nil];
    else if (mode == N2EscClose) [self.window performClose:nil];
    else if (mode == N2EscCloseSplit) { if (self.allViews.count < 2) return NO; [self performSelector:@selector(splitNone:) withObject:nil]; }
    return YES;
}

#pragma mark - 選單狀態

- (BOOL)validateExtraItem:(NSMenuItem *)item handled:(BOOL *)handled {
    SEL a = item.action;
    *handled = YES;
    if (a == @selector(setHighlightMode:)) {
        NSInteger mode = N2Settings.highlightSelection ? [UD() integerForKey:N2KeyHighlightMode] : N2HighlightOff;
        item.state = item.tag == mode ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    }
    if (a == @selector(toggleEditWholeDocument:)) { item.state = [UD() boolForKey:N2KeyEditWholeDocument] ? NSControlStateValueOn : NSControlStateValueOff; return YES; }
    if (a == @selector(setEvalMode:)) { item.state = item.tag == [UD() integerForKey:N2KeyEvalMode] ? NSControlStateValueOn : NSControlStateValueOff; return YES; }
    if (a == @selector(toggleTransparency:)) { item.state = self.window.alphaValue < 1 ? NSControlStateValueOn : NSControlStateValueOff; return YES; }
    if (a == @selector(toggleFileReadOnly:)) {
        NSURL *u = self.plainFileURL;
        NSNumber *locked = nil;
        [u removeCachedResourceValueForKey:NSURLIsUserImmutableKey];
        [u getResourceValue:&locked forKey:NSURLIsUserImmutableKey error:nil];
        item.state = locked.boolValue ? NSControlStateValueOn : NSControlStateValueOff;
        return u != nil;
    }
    for (SEL s : {@selector(renameFile:), @selector(openNextSibling:), @selector(openPreviousSibling:), @selector(createDesktopAlias:),
                  @selector(launchDocument:), @selector(openWithApplication:), @selector(addFavorite:)})
        if (a == s) return self.plainFileURL != nil;
    if (a == @selector(showFileInfo:)) return self.plainFileURL != nil || self.doc.archiveLink != nil;
    if (a == @selector(goToLastChange:)) return [self send:SCI_CANUNDO] != 0;
    *handled = NO;
    return YES;
}

#pragma mark - 我的最愛

- (IBAction)addFavorite:(id)sender {
    NSString *p = self.plainFileURL.path;
    if (!p) { NSBeep(); return; }
    NSMutableArray *all = [([UD() stringArrayForKey:N2KeyFavorites] ?: @[]) mutableCopy];
    if (![all containsObject:p]) { [all addObject:p]; [UD() setObject:all forKey:N2KeyFavorites]; }
}

@end

#pragma mark - 我的最愛（選單與管理視窗）

@interface N2Favorites : NSObject <NSMenuDelegate, NSTableViewDataSource, NSTableViewDelegate>
@end
@implementation N2Favorites {
    NSWindow *_window;
    NSTableView *_table;
    NSMutableArray<NSString *> *_items;
}
+ (N2Favorites *)shared { static N2Favorites *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [N2Favorites new]; }); return f; }

- (void)menuNeedsUpdate:(NSMenu *)m {
    while (m.numberOfItems > 3) [m removeItemAtIndex:3];   // 前三項固定：加入目前檔案、管理、分隔線
    for (NSString *p in [UD() stringArrayForKey:N2KeyFavorites]) {
        NSMenuItem *it = [m addItemWithTitle:p.lastPathComponent action:@selector(openFavorite:) keyEquivalent:@""];
        it.target = self;
        it.representedObject = p;
        it.toolTip = p;
        NSImage *icon = [[NSWorkspace.sharedWorkspace iconForFile:p] copy];
        icon.size = NSMakeSize(16, 16);
        it.image = icon;
    }
}
- (BOOL)validateMenuItem:(NSMenuItem *)it {
    return it.action != @selector(openFavorite:) || [NSFileManager.defaultManager fileExistsAtPath:it.representedObject];
}
- (void)openFavorite:(NSMenuItem *)it {
    [NSDocumentController.sharedDocumentController openDocumentWithContentsOfURL:[NSURL fileURLWithPath:it.representedObject] display:YES
        completionHandler:^(NSDocument *d, BOOL already, NSError *e) { if (e) [NSApp presentError:e]; }];
}

- (IBAction)manageFavorites:(id)sender {
    _items = [([UD() stringArrayForKey:N2KeyFavorites] ?: @[]) mutableCopy];
    if (!_window) {
        _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 520, 320)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];
        _window.releasedWhenClosed = NO;
        _window.title = N2L(@"我的最愛");
        _table = [NSTableView new];
        _table.headerView = nil;
        _table.dataSource = self; _table.delegate = self;
        _table.allowsMultipleSelection = YES;
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"p"];
        c.width = 480; c.editable = NO;
        [_table addTableColumn:c];
        [_table registerForDraggedTypes:@[NSPasteboardTypeString]];
        NSScrollView *s = [[NSScrollView alloc] initWithFrame:NSMakeRect(12, 50, 496, 258)];
        s.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        s.hasVerticalScroller = YES; s.borderType = NSBezelBorder; s.documentView = _table;
        [_window.contentView addSubview:s];
        CGFloat x = 12;
        for (NSArray *b in @[@[N2L(@"移除"), @"removeFavorite:"], @[N2L(@"上移"), @"moveFavoriteUp:"], @[N2L(@"下移"), @"moveFavoriteDown:"]]) {
            NSButton *button = [NSButton buttonWithTitle:N2L(b[0]) target:self action:NSSelectorFromString(b[1])];
            [button sizeToFit];
            button.frameOrigin = NSMakePoint(x, 10);
            x = NSMaxX(button.frame) + 4;
            [_window.contentView addSubview:button];
        }
        [_window center];
    }
    [_table reloadData];
    [_window makeKeyAndOrderFront:nil];
}
- (void)store:(NSInteger)select {
    [UD() setObject:_items forKey:N2KeyFavorites];
    [_table reloadData];
    if (select >= 0 && select < (NSInteger)_items.count) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)select] byExtendingSelection:NO];
}
- (void)removeFavorite:(id)s { [_items removeObjectsAtIndexes:_table.selectedRowIndexes]; [self store:-1]; }
- (void)move:(NSInteger)d {
    NSInteger r = _table.selectedRow, to = r + d;
    if (r < 0 || to < 0 || to >= (NSInteger)_items.count) { NSBeep(); return; }
    [_items exchangeObjectAtIndex:(NSUInteger)r withObjectAtIndex:(NSUInteger)to];
    [self store:to];
}
- (void)moveFavoriteUp:(id)s { [self move:-1]; }
- (void)moveFavoriteDown:(id)s { [self move:1]; }
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return (NSInteger)_items.count; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)r { return _items[(NSUInteger)r].stringByAbbreviatingWithTildeInPath; }
@end

void N2InstallFavoritesMenu(NSMenu *menu) {
    NSMenuItem *add = [menu addItemWithTitle:N2L(@"加入目前檔案…") action:@selector(addFavorite:) keyEquivalent:@""];
    (void)add;
    NSMenuItem *manage = [menu addItemWithTitle:N2L(@"管理…") action:@selector(manageFavorites:) keyEquivalent:@""];
    manage.target = N2Favorites.shared;
    [menu addItem:NSMenuItem.separatorItem];
    menu.delegate = N2Favorites.shared;
}

// Esc 功能與「失去焦點時儲存」：整個程式只安裝一次
void N2InstallExtras(void) {
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        if (e.keyCode != 53 || (e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift))) return e;
        EditorWindowController *ed = e.window.windowController;
        if (![ed isKindOfClass:EditorWindowController.class] || e.window.attachedSheet) return e;
        id content = ed.sci.content;
        if (e.window.firstResponder != content || [content hasMarkedText]) return e;   // 輸入法組字中、工具列等其他焦點不處理
        return [ed handleEscape] ? nil : e;
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        for (NSDocument *d in NSDocumentController.sharedDocumentController.documents)
            if ([d isKindOfClass:Document.class]) [((Document *)d).editor saveOnFocusLoss];
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        EditorWindowController *ed = NSApp.mainWindow.windowController;
        if ([ed isKindOfClass:EditorWindowController.class]) [ed checkFileChangedOnDisk];
    }];
}
