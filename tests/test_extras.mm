// 進階編輯指令：換行轉換、括號與引號、標籤、對齊行；正規表示式引擎（Boost.Regex）在實際編輯區的搜尋與取代；文字畫轉換
#import <Cocoa/Cocoa.h>
#import "ScintillaView.h"
#include "BoostRegexSearch.h"
#include "EditorExtrasCore.h"
#include "ImageTextCore.h"

using namespace xs::extras;
static int fails = 0, passes = 0;
static void Check(bool ok, const char *name) {
    if (ok) { passes++; printf("  ✓ %s\n", name); } else { fails++; printf("  ✗ %s\n", name); }
}
static ScintillaView *v;
static sptr_t S(unsigned m, uptr_t w = 0, sptr_t l = 0) { return [v message:m wParam:w lParam:l]; }
static void Set(const std::string &s) { S(SCI_CLEARALL); S(SCI_ADDTEXT, s.size(), (sptr_t)s.data()); }
static std::string Text() { return std::string((const char *)S(SCI_GETCHARACTERPOINTER), (size_t)S(SCI_GETLENGTH)); }
static const int kFlags = SCFIND_REGEXP | (int)(SCFIND_REGEXP_EMPTYMATCH_ALL | SCFIND_REGEXP_EMPTYMATCH_ALLOWATSTART | SCFIND_REGEXP_SKIPCRLFASONE);
static std::string Find(const std::string &re, int flags = SCFIND_MATCHCASE, bool back = false) {
    S(SCI_SETSTATUS, 0);
    S(SCI_SETTARGETSTART, back ? S(SCI_GETLENGTH) : 0); S(SCI_SETTARGETEND, back ? 0 : S(SCI_GETLENGTH));
    S(SCI_SETSEARCHFLAGS, kFlags | flags);
    sptr_t r = S(SCI_SEARCHINTARGET, re.size(), (sptr_t)re.data());
    if (S(SCI_GETSTATUS) == SC_STATUS_WARN_REGEX) return "ERR";
    if (r < 0) return "NONE";
    return Text().substr((size_t)r, (size_t)(S(SCI_GETTARGETEND) - r));
}
static std::string Replace(const std::string &re, const std::string &with) {
    Find(re);
    S(SCI_REPLACETARGETRE, with.size(), (sptr_t)with.data());
    return Text();
}

int main() {
    @autoreleasepool {
        Check(convertEol("a\nb\r\nc\rd", 0) == "a\r\nb\r\nc\r\nd" && convertEol("a\r\nb", 2) == "a\nb" && convertEol("a\nb", 1) == "a\rb", "換行統一成文件的格式");

        auto pair = [](const char *s, size_t c, bool q) { auto p = enclosingPair(s, c, q); return p ? std::to_string(p->first) + "," + std::to_string(p->second) : std::string("-"); };
        Check(pair("f(a(b)c)", 4, false) == "3,5" && pair("f(a(b)c)", 6, false) == "1,7" && pair("abc", 1, false) == "-", "包住游標的括號（巢狀）");
        Check(pair("(a) b (c)", 5, false) == "-" && pair("{[x]}", 2, false) == "1,3", "游標在括號外不動作");
        Check(pair("x = \"a b\" + 'c'", 6, true) == "4,8" && pair("x = \"a b\" + 'c'", 13, true) == "12,14" && pair("a\\\"b", 2, true) == "-", "包住游標的引號");
        Check(pair("don't (x)", 2, true) == "-" && pair("\"a\" x \"b\"", 5, true) == "-", "兩段引號之間與單獨的撇號不算");

        Check(closingTag("<div class=\"a\">") == "</div>" && closingTag("<br/>").empty() && closingTag("<!-- x -->").empty() && closingTag("<a:b>") == "</a:b>", "結尾標籤");
        Check(autoCloseTag("<p>x<b title='1>0'>", true) == "</b>" && autoCloseTag("<BR>", true).empty() && autoCloseTag("<br>", false) == "</br>" &&
              autoCloseTag("</b>", true).empty() && autoCloseTag("a > b >", true).empty() && autoCloseTag("if (a >", true).empty(), "輸入 > 時自動關閉標籤");

        std::vector<std::u16string> in = {u"  a bb", u"", u"  ccc dddd ee"};
        auto out = alignLines(in, Align::right, 4, true);
        Check(out[0] == u"         a bb" && out[1].empty() && out[2] == u"  ccc dddd ee", "靠右對齊");
        Check(alignLines(in, Align::center, 4, true)[0] == u"     a bb", "置中對齊");
        out = alignLines({u"a b c", u"aaaa bbbb cccc"}, Align::justify, 4, true);
        Check(out[0] == u"a     b      c" && out[0].size() == 14, "左右對齊（多出的空格放在後面的間隔）");
        out = alignLines({u"a b c", u"aaaa bbbb cccc"}, Align::justifyParagraph, 4, true);
        Check(out[0].size() == 14 && out[1] == u"aaaa bbbb cccc", "左右對齊：段落最後一行除外");
        Check(alignLines({u"\tx", u"\t中文字"}, Align::right, 4, false)[0] == u"\t     x", "定位字元縮排與全形字寬度");

        v = [[ScintillaView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        S(SCI_SETCODEPAGE, SC_CP_UTF8);
        Set("foo123 bar45\r\n中文測試 abc\r\n");
        Check(Find("\\d+(?=\\s)") == "123", "向前環視");
        Check(Find("(?<=bar)\\d+") == "45", "向後環視（原本的引擎不支援）");
        Check(Find("\\w+測試") == "中文測試", "中文單字字元");
        Check(Find("[一-龥]{2}") == "中文", "中文範圍");
        Check(Find("^.*$", SCFIND_MATCHCASE, true) == "", "往回找：最後的空行");
        Check(Find("ABC") == "NONE" && Find("ABC", 0) == "abc", "大小寫");
        Check(Find("(abc") == "ERR", "規則錯誤會回報");
        Check(Find("r45$") == "r45" && Find("^中文") == "中文", "行首行尾（CRLF）");
        Set("2026-12-17");
        Check(Replace("(\\d+)-(\\d+)-(\\d+)", "$3/$2/$1") == "17/12/2026", "以群組取代");
        Set("name"); Check(Replace("(\\w+)", "\\U$1\\E 中") == "NAME 中", "取代時轉大寫與中文");
        Set("a😀b"); Check(Find("😀.") == "😀b" && Find("a.b") == "a😀b", "表情符號算一個字元");

        using namespace xs::imageText;
        Image img; img.width = 2; img.height = 1; img.bgra = {0, 0, 0, 255, 255, 255, 255, 255};
        Options o; o.columns = 4; o.rows = 2; o.keepAspect = false;
        auto art = render(img, o, {{u"　", 0}, {u"黑", 0.8}}, u"\n");
        Check(art == u"黑黑　　\n黑黑　　", "圖片轉文字畫：暗部用密集字");
        o.invert = true;
        Check(render(img, o, {{u"　", 0}, {u"黑", 0.8}}, u"\n") == u"　　黑黑\n　　黑黑", "明暗反轉");

        printf(fails ? "失敗 %d 項\n" : "全部通過（%d 項）\n", fails ? fails : passes);
        return fails ? 1 : 0;
    }
}
