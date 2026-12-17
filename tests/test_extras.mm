// 進階編輯指令：換行轉換、括號與引號、標籤、對齊行；正規表示式引擎（Boost.Regex）在實際編輯區的搜尋與取代；文字畫轉換
#import <Cocoa/Cocoa.h>
#import "ScintillaView.h"
#include "StyleSchemeCore.h"
#include "CommandLineCore.h"
extern bool N2FastWordNavigation;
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

        // 語法配色字串與配色檔
        {
            using namespace xs::scheme;
            xs::scheme::Style st = parse("font:Courier New; size:+2; BOLD; fore:#12aBcD; back:#zzz; unknown:1; eolfilled; alpha:300");
            Check(st.font == "Courier New" && st.bold && !st.italic && st.fore == 0xCDAB12 && !st.back && st.eolFilled && st.alpha == 255, "解析樣式字串（略過錯誤項目）");
            Check(format(st) == "font:Courier New; size:+2; bold; fore:#12ABCD; eolfilled; alpha:255" && format(parse(format(st))) == format(st), "樣式字串往返");
            Check(parse("fore:#00007F,bold").bold && parse("fore:#00007F,bold").fore == 0x7F0000, "Windows 版用逗號分隔的配置");
            Check(resolveSize("+2", 13) == 15 && resolveSize("10", 13) == 10 && resolveSize("", 13) == 13 && resolveSize("-99", 13) == 4, "相對大小");
            auto ini = parseIni("\xEF\xBB\xBF; c\r\n[A B]\r\nx = 1=2\r\n\r\n[C]\ny=\n");
            Check(ini.size() == 2 && ini[0].first == "A B" && ini[0].second[0].second == "1=2" && ini[1].second[0].second.empty() && parseIni(formatIni(ini)) == ini, "配色檔往返");
            auto ext = parseExtensions(".C; cpp,*.h ; cpp");
            Check(ext == std::vector<std::string>{"c", "cpp", "h"}, "副檔名清單");
        }
        // 命令列
        {
            using namespace xs::cmdline;
            auto o1 = parse({"-g", "10,5", "/tmp/a b.txt", "-e", "UTF-8", "--lf", "-ApplePersistenceIgnoreState", "YES", "-o", "--", "-x"});
            Check(o1.error.empty() && o1.hasGoto && o1.line == 10 && o1.column == 5 && o1.encoding == "utf8" && o1.eol == 2 && o1.onTop &&
                  o1.files == std::vector<std::string>{"/tmp/a b.txt", "-x"} && o1.language.empty(), "參數、路徑與 -- 之後的檔名");
            auto o2 = parse({"-g", "-1", "-m-r", "a.b", "--goto=3", "-p", "0,0,800,600", "-z", "notepad.exe"});
            Check(o2.error.empty() && o2.line == 3 && o2.matchLast && o2.matchRegex && !o2.matchEscapes && o2.match == "a.b" && o2.hasFrame && o2.files.empty(), "尋找、視窗位置、略過參數");
            Check(!parse({"-g", "x"}).error.empty() && !parse({"-g"}).error.empty() && !parse({"--nope"}).error.empty() && !parse({"-e", "klingon"}).error.empty() && !parse({"-g", "0"}).error.empty(), "錯誤的參數會回報");
            Check(parse({}).empty() && parse({"-NSDocumentRevisionsDebugMode", "YES"}).empty() && !parse({"-c"}).empty(), "系統參數不算要求");
            Check(unescape("a\\n\\x41\\\\") == "a\nA\\", "反斜線符號");
        }
        // 加速單字導覽
        {
            Set("foo(bar).baz  中文。字 end\n    next\n\nlast");
            const auto walk = [&](unsigned message, sptr_t from) {
                std::string r; S(SCI_GOTOPOS, from);
                for (int i = 0; i < 12; i++) { sptr_t before = S(SCI_GETCURRENTPOS); S(message); sptr_t now = S(SCI_GETCURRENTPOS); if (now == before) break; r += std::to_string(now) + " "; }
                return r;
            };
            const std::string normal = walk(SCI_WORDRIGHT, 0);
            N2FastWordNavigation = true;
            const std::string right = walk(SCI_WORDRIGHT, 0), left = walk(SCI_WORDLEFT, S(SCI_GETLENGTH));
            N2FastWordNavigation = false;
            Check(right == "14 27 30 35 39 41 45 " && left == "41 39 35 31 30 27 14 0 ", "以空白分隔的整段移動（中文不會被切開）");
            Check(normal != right && walk(SCI_WORDRIGHT, 0) == normal, "關閉後恢復原本的單字移動");
        }

        printf(fails ? "失敗 %d 項\n" : "全部通過（%d 項）\n", fails ? fails : passes);
        return fails ? 1 : 0;
    }
}
