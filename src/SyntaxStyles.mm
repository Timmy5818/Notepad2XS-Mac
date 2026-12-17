#import "SyntaxStyles.h"
#import "ScintillaView.h"
#import "EditorExtras.h"
#import "Localization.h"
#include "SciLexer.h"
#include "StyleSchemeCore.h"
#include <vector>

// Scintilla 的顏色是 0xBBGGRR
static constexpr long RGB(int r, int g, int b) { return r | (g << 8) | (b << 16); }

static const long kComment   = RGB(0x00, 0x80, 0x00);
static const long kKeyword   = RGB(0x00, 0x00, 0xFF);
static const long kKeyword2  = RGB(0x26, 0x7F, 0x99);
static const long kString    = RGB(0xA3, 0x15, 0x15);
static const long kNumber    = RGB(0xC8, 0x50, 0x00);
static const long kPreproc   = RGB(0x80, 0x40, 0x80);
static const long kOperator  = RGB(0x40, 0x40, 0x40);
static const long kTag       = RGB(0x80, 0x00, 0x00);
static const long kAttr      = RGB(0xE5, 0x00, 0x00);
static const long kHeading   = RGB(0x00, 0x00, 0x80);

struct LangInfo {
    NSString *langID;
    NSString *name;
    const char *lexer;
    NSArray<NSString *> *extensions;
};

static NSDictionary *ExtensionTable(void);

static const std::vector<LangInfo> &Languages() {
    static std::vector<LangInfo> langs = {
        { @"text",     @"純文字",        nullptr,      @[@"txt", @"log"] },
        { @"c",        @"C / C++",       "cpp",        @[@"c", @"h", @"cpp", @"cxx", @"cc", @"hpp", @"hxx", @"hh", @"inl"] },
        { @"objc",     @"Objective-C",   "cpp",        @[@"m", @"mm"] },
        { @"java",     @"Java",          "cpp",        @[@"java"] },
        { @"kotlin",   @"Kotlin",        "cpp",        @[@"kt", @"kts"] },
        { @"csharp",   @"C#",            "cpp",        @[@"cs"] },
        { @"js",       @"JavaScript",    "cpp",        @[@"js", @"mjs", @"cjs", @"jsx"] },
        { @"ts",       @"TypeScript",    "cpp",        @[@"ts", @"tsx"] },
        { @"swift",    @"Swift",         "cpp",        @[@"swift"] },
        { @"json",     @"JSON",          "json",       @[@"json", @"jsonc"] },
        { @"python",   @"Python",        "python",     @[@"py", @"pyw"] },
        { @"php",      @"PHP",           "hypertext",  @[@"php", @"phtml"] },
        { @"html",     @"HTML",          "hypertext",  @[@"html", @"htm", @"xhtml", @"vue"] },
        { @"xml",      @"XML",           "xml",        @[@"xml", @"plist", @"xsd", @"xsl", @"svg", @"csproj", @"vcxproj", @"props", @"targets", @"resx"] },
        { @"css",      @"CSS",           "css",        @[@"css", @"scss", @"less"] },
        { @"sql",      @"SQL",           "sql",        @[@"sql"] },
        { @"bash",     @"Shell",         "bash",       @[@"sh", @"bash", @"zsh", @"command"] },
        { @"batch",    @"Batch",         "batch",      @[@"bat", @"cmd"] },
        { @"ini",      @"INI / 設定檔",   "props",      @[@"ini", @"inf", @"cfg", @"conf", @"properties", @"reg"] },
        { @"markdown", @"Markdown",      "markdown",   @[@"md", @"markdown"] },
        { @"makefile", @"Makefile",      "makefile",   @[@"mak", @"mk"] },
        { @"diff",     @"Diff",          "diff",       @[@"diff", @"patch"] },
    };
    return langs;
}

static const LangInfo *Find(NSString *langID) {
    for (const auto &l : Languages()) if ([l.langID isEqualToString:langID]) return &l;
    return &Languages()[0];
}

NSArray<NSString *> *N2SyntaxLanguageIDs(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (const auto &l : Languages()) [a addObject:l.langID];
    return a;
}

NSString *N2SyntaxDisplayName(NSString *langID) { return Find(langID)->name; }

NSString *N2SyntaxLanguageForFileName(NSString *fileName) {
    if (fileName.length == 0) return @"text";
    NSString *base = fileName.lastPathComponent.lowercaseString;
    if ([base isEqualToString:@"makefile"] || [base isEqualToString:@"gnumakefile"]) return @"makefile";
    if ([base hasPrefix:@".bash"] || [base hasPrefix:@".zsh"] || [base isEqualToString:@".profile"]) return @"bash";
    if ([base isEqualToString:@".gitconfig"] || [base isEqualToString:@".editorconfig"]) return @"ini";
    NSString *ext = base.pathExtension;
    if (ext.length == 0) return @"text";
    // 使用者自訂的關聯副檔名優先；自訂過的語言不再使用內建清單
    NSDictionary *custom = ExtensionTable();
    for (const auto &l : Languages()) {
        id list = custom[l.langID];
        if (![list isKindOfClass:NSString.class]) continue;
        for (const auto &e : xs::scheme::parseExtensions([list UTF8String])) if ([ext isEqualToString:@(e.c_str())]) return l.langID;
    }
    for (const auto &l : Languages()) if (!custom[l.langID] && [l.extensions containsObject:ext]) return l.langID;
    return @"text";
}

// ---- 關鍵字 ----
static const char *kCKeywords =
    "alignas alignof asm auto bool break case catch char char8_t char16_t char32_t class const constexpr consteval constinit "
    "const_cast continue co_await co_return co_yield decltype default delete do double dynamic_cast else enum explicit export "
    "extern false float for friend goto if inline int long mutable namespace new noexcept nullptr operator private protected "
    "public register reinterpret_cast return short signed sizeof static static_assert static_cast struct switch template this "
    "thread_local throw true try typedef typeid typename union unsigned using virtual void volatile wchar_t while "
    "size_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t NULL";
static const char *kObjCKeywords =
    "@interface @implementation @end @protocol @property @synthesize @dynamic @class @selector @encode @try @catch @finally "
    "@throw @autoreleasepool @optional @required @import self super nil Nil YES NO id instancetype SEL BOOL IMP "
    "nonatomic atomic strong weak copy assign retain readonly readwrite nullable nonnull";
static const char *kJavaKeywords =
    "abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally "
    "float for goto if implements import instanceof int interface long native new package private protected public return short "
    "static strictfp super switch synchronized this throw throws transient try void volatile while true false null var record "
    "sealed permits yield";
static const char *kKotlinKeywords =
    "as as? break class continue do else false for fun if in !in interface is !is null object package return super this throw "
    "true try typealias typeof val var when while by catch constructor delegate dynamic field file finally get import init param "
    "property receiver set setparam where actual abstract annotation companion const crossinline data enum expect external final "
    "infix inline inner internal lateinit noinline open operator out override private protected public reified sealed suspend "
    "tailrec vararg";
static const char *kCSharpKeywords =
    "abstract as base bool break byte case catch char checked class const continue decimal default delegate do double else enum "
    "event explicit extern false finally fixed float for foreach goto if implicit in int interface internal is lock long namespace "
    "new null object operator out override params private protected public readonly ref return sbyte sealed short sizeof stackalloc "
    "static string struct switch this throw true try typeof uint ulong unchecked unsafe ushort using virtual void volatile while "
    "var async await dynamic get set value yield record init";
static const char *kJSKeywords =
    "async await break case catch class const continue debugger default delete do else export extends false finally for from "
    "function get if import in instanceof let new null of return set static super switch this throw true try typeof undefined "
    "var void while with yield";
static const char *kTSKeywords =
    "abstract any as asserts bigint boolean declare enum implements infer interface is keyof module namespace never number "
    "object private protected public readonly require string symbol type unique unknown";
static const char *kSwiftKeywords =
    "associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private protocol "
    "public rethrows static struct subscript typealias var break case continue default defer do else fallthrough for guard if in "
    "repeat return switch where while as Any catch false is nil super self Self throw throws true try async await actor some";
static const char *kPythonKeywords =
    "False None True and as assert async await break class continue def del elif else except finally for from global if import "
    "in is lambda nonlocal not or pass raise return try while with yield match case";
static const char *kPythonBuiltins =
    "abs all any bin bool bytes callable chr dict dir divmod enumerate eval exec filter float format frozenset getattr globals "
    "hasattr hash help hex id input int isinstance issubclass iter len list locals map max min next object oct open ord pow print "
    "property range repr reversed round set setattr slice sorted staticmethod str sum super tuple type vars zip self cls";
static const char *kSQLKeywords =
    "add all alter and any as asc between by case check column constraint create cross database default delete desc distinct "
    "drop else end exec exists foreign from full group having in index inner insert into is join key left like limit not null "
    "on or order outer primary procedure references right rownum select set table then top truncate union unique update values "
    "view when where with begin commit rollback transaction declare int integer varchar nvarchar char text date datetime "
    "decimal numeric float bit count sum avg min max";
static const char *kBashKeywords =
    "if then else elif fi case esac for select while until do done in function time coproc return exit break continue "
    "local export readonly declare typeset unset shift source alias echo printf read cd pwd test eval exec trap set";
static const char *kBatchKeywords =
    "rem set if else exist errorlevel for in do break call copy chcp cd chdir choice cls country ctty date del erase dir echo "
    "exit goto loadfix loadhigh mkdir md move path pause prompt rename ren rmdir rd shift time type ver verify vol com con lpt "
    "nul defined not equ neq lss leq gtr geq setlocal endlocal enabledelayedexpansion pushd popd start title";
static const char *kHTMLTags =
    "a abbr address area article aside audio b base bdi bdo blockquote body br button canvas caption cite code col colgroup "
    "data datalist dd del details dfn dialog div dl dt em embed fieldset figcaption figure footer form h1 h2 h3 h4 h5 h6 head "
    "header hr html i iframe img input ins kbd label legend li link main map mark meta meter nav noscript object ol optgroup "
    "option output p param picture pre progress q rp rt ruby s samp script section select small source span strong style sub "
    "summary sup table tbody td template textarea tfoot th thead time title tr track u ul var video wbr "
    "class id style href src alt type name value content rel charset lang width height action method placeholder disabled "
    "checked selected readonly for target onclick onload onchange";
static const char *kPHPKeywords =
    "abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty "
    "enddeclare endfor endforeach endif endswitch endwhile eval exit extends final finally fn for foreach function global goto "
    "if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected "
    "public readonly require require_once return static switch throw trait try unset use var while xor yield true false null";
static const char *kCSSProps =
    "align-content align-items align-self all animation background background-color background-image border border-bottom "
    "border-color border-left border-radius border-right border-top bottom box-shadow box-sizing clear color column-gap content "
    "cursor display flex flex-direction flex-grow flex-shrink flex-wrap float font font-family font-size font-style font-weight "
    "gap grid grid-template-columns grid-template-rows height justify-content left letter-spacing line-height list-style margin "
    "margin-bottom margin-left margin-right margin-top max-height max-width min-height min-width opacity outline overflow "
    "overflow-x overflow-y padding padding-bottom padding-left padding-right padding-top position right text-align "
    "text-decoration text-transform top transform transition vertical-align visibility white-space width word-break z-index";

static void Send(ScintillaView *v, unsigned int msg, uptr_t w, sptr_t l) { [v message:msg wParam:w lParam:l]; }
static void Fore(ScintillaView *v, int style, long color) { Send(v, SCI_STYLESETFORE, style, color); }
static void Bold(ScintillaView *v, int style) { Send(v, SCI_STYLESETBOLD, style, 1); }
static void Italic(ScintillaView *v, int style) { Send(v, SCI_STYLESETITALIC, style, 1); }
static void Keywords(ScintillaView *v, int set, const char *words) { Send(v, SCI_SETKEYWORDS, set, (sptr_t)words); }

static void StyleCpp(ScintillaView *v) {
    for (int s : {SCE_C_COMMENT, SCE_C_COMMENTLINE, SCE_C_COMMENTDOC, SCE_C_COMMENTLINEDOC, SCE_C_COMMENTDOCKEYWORD})
        Fore(v, s, kComment);
    for (int s : {SCE_C_STRING, SCE_C_CHARACTER, SCE_C_STRINGRAW, SCE_C_VERBATIM, SCE_C_TRIPLEVERBATIM, SCE_C_REGEX,
                  SCE_C_HASHQUOTEDSTRING, SCE_C_STRINGEOL})
        Fore(v, s, kString);
    Fore(v, SCE_C_NUMBER, kNumber);
    Fore(v, SCE_C_WORD, kKeyword); Bold(v, SCE_C_WORD);
    Fore(v, SCE_C_WORD2, kKeyword2);
    Fore(v, SCE_C_PREPROCESSOR, kPreproc);
    Fore(v, SCE_C_OPERATOR, kOperator);
    Send(v, SCI_SETPROPERTY, (uptr_t)"lexer.cpp.track.preprocessor", (sptr_t)"0");
}

static void StyleHTML(ScintillaView *v) {
    for (int s : {SCE_H_TAG, SCE_H_TAGEND, SCE_H_XMLSTART, SCE_H_XMLEND}) Fore(v, s, kTag);
    Fore(v, SCE_H_TAGUNKNOWN, kTag);
    Fore(v, SCE_H_ATTRIBUTE, kAttr); Fore(v, SCE_H_ATTRIBUTEUNKNOWN, kAttr);
    Fore(v, SCE_H_NUMBER, kNumber);
    Fore(v, SCE_H_DOUBLESTRING, kKeyword); Fore(v, SCE_H_SINGLESTRING, kKeyword);
    Fore(v, SCE_H_COMMENT, kComment); Fore(v, SCE_H_XCCOMMENT, kComment);
    Fore(v, SCE_H_ENTITY, kPreproc);
    Fore(v, SCE_H_CDATA, kString);
    Fore(v, SCE_H_SGML_DEFAULT, kPreproc); Fore(v, SCE_H_SGML_COMMAND, kPreproc);
    // 內嵌 JavaScript
    for (int s : {SCE_HJ_COMMENT, SCE_HJ_COMMENTLINE, SCE_HJ_COMMENTDOC}) Fore(v, s, kComment);
    Fore(v, SCE_HJ_KEYWORD, kKeyword); Bold(v, SCE_HJ_KEYWORD);
    for (int s : {SCE_HJ_DOUBLESTRING, SCE_HJ_SINGLESTRING, SCE_HJ_REGEX}) Fore(v, s, kString);
    Fore(v, SCE_HJ_NUMBER, kNumber);
    // 內嵌 PHP
    Fore(v, SCE_HPHP_WORD, kKeyword); Bold(v, SCE_HPHP_WORD);
    Fore(v, SCE_HPHP_HSTRING, kString); Fore(v, SCE_HPHP_SIMPLESTRING, kString);
    Fore(v, SCE_HPHP_COMMENT, kComment); Fore(v, SCE_HPHP_COMMENTLINE, kComment);
    Fore(v, SCE_HPHP_NUMBER, kNumber);
    Fore(v, SCE_HPHP_VARIABLE, kKeyword2); Fore(v, SCE_HPHP_HSTRING_VARIABLE, kKeyword2);
    Fore(v, SCE_H_QUESTION, kPreproc);
}

NSString *N2SyntaxLineComment(NSString *langID) {
    static NSDictionary *map = @{
        @"c": @"//", @"objc": @"//", @"java": @"//", @"kotlin": @"//", @"csharp": @"//", @"js": @"//", @"ts": @"//",
        @"swift": @"//", @"json": @"//", @"php": @"//", @"python": @"#", @"bash": @"#", @"makefile": @"#",
        @"ini": @";", @"sql": @"--", @"batch": @"REM",
    };
    return map[langID];
}

NSArray<NSString *> *N2SyntaxBlockComment(NSString *langID) {
    static NSDictionary *map = @{
        @"c": @[@"/*", @"*/"], @"objc": @[@"/*", @"*/"], @"java": @[@"/*", @"*/"], @"kotlin": @[@"/*", @"*/"],
        @"csharp": @[@"/*", @"*/"], @"js": @[@"/*", @"*/"], @"ts": @[@"/*", @"*/"], @"swift": @[@"/*", @"*/"],
        @"css": @[@"/*", @"*/"], @"sql": @[@"/*", @"*/"], @"php": @[@"/*", @"*/"], @"json": @[@"/*", @"*/"],
        @"html": @[@"<!--", @"-->"], @"xml": @[@"<!--", @"-->"], @"markdown": @[@"<!--", @"-->"],
        @"python": @[@"\"\"\"", @"\"\"\""],
    };
    return map[langID];
}

#pragma mark - 自訂語法配色

// 不是 Scintilla 樣式編號的特殊項目（選取、游標…）
enum { kSelection = -1, kWhitespace = -2, kCaretLine = -3, kCaret = -4, kEdge = -5, kSameText = -6, kLineSpacing = -7 };

struct StyleGroup {
    const char *key;            // 與 Windows 版配色檔相同的名稱
    NSString *title;
    std::vector<int> styles;
};

static const std::vector<StyleGroup> &BaseGroups() {
    static const std::vector<StyleGroup> g = {
        {"Default Style", @"預設樣式", {STYLE_DEFAULT}},
        {"Margins and Line Numbers", @"邊界與行號", {STYLE_LINENUMBER}},
        {"Matching Braces", @"對應括號", {STYLE_BRACELIGHT}},
        {"Matching Braces Error", @"括號不相符", {STYLE_BRACEBAD}},
        {"Control Characters (Font)", @"控制字元", {STYLE_CONTROLCHAR}},
        {"Indentation Guide (Color)", @"縮排輔助線", {STYLE_INDENTGUIDE}},
        {"Selected Text (Colors)", @"選取的文字", {kSelection}},
        {"Whitespace (Colors, Size 0-5)", @"空白字元", {kWhitespace}},
        {"Current Line Background (Color)", @"目前行的背景", {kCaretLine}},
        {"Caret (Color, Size 1-20)", @"文字游標（大小 1～20）", {kCaret}},
        {"Long Line Marker (Colors)", @"長行標記", {kEdge}},
        {"Same Text Highlight (Color)", @"相同文字的醒目提示", {kSameText}},
        {"Extra Line Spacing (Size)", @"額外行距（大小）", {kLineSpacing}},
    };
    return g;
}

static const std::vector<StyleGroup> &LanguageGroups(NSString *langID) {
    static const std::vector<StyleGroup> none,
    cpp = {
        {"Comment", @"註解", {SCE_C_COMMENT, SCE_C_COMMENTLINE, SCE_C_COMMENTDOC, SCE_C_COMMENTLINEDOC, SCE_C_COMMENTDOCKEYWORD, SCE_C_COMMENTDOCKEYWORDERROR}},
        {"Keyword", @"關鍵字", {SCE_C_WORD}},
        {"Keyword 2", @"第二組關鍵字", {SCE_C_WORD2}},
        {"Identifier", @"識別名稱", {SCE_C_IDENTIFIER}},
        {"String", @"字串", {SCE_C_STRING, SCE_C_CHARACTER, SCE_C_STRINGEOL, SCE_C_VERBATIM, SCE_C_STRINGRAW, SCE_C_TRIPLEVERBATIM, SCE_C_HASHQUOTEDSTRING}},
        {"Regex", @"正規表示式", {SCE_C_REGEX}},
        {"Number", @"數字", {SCE_C_NUMBER}},
        {"Operator", @"運算子", {SCE_C_OPERATOR}},
        {"Preprocessor", @"前置處理指令", {SCE_C_PREPROCESSOR}},
    },
    json = {
        {"Property name", @"屬性名稱", {SCE_JSON_PROPERTYNAME}},
        {"String", @"字串", {SCE_JSON_STRING, SCE_JSON_URI, SCE_JSON_COMPACTIRI}},
        {"Number", @"數字", {SCE_JSON_NUMBER}},
        {"Keyword", @"關鍵字", {SCE_JSON_KEYWORD}},
        {"Escape sequence", @"跳脫字元", {SCE_JSON_ESCAPESEQUENCE}},
        {"Operator", @"運算子", {SCE_JSON_OPERATOR}},
        {"Comment", @"註解", {SCE_JSON_LINECOMMENT, SCE_JSON_BLOCKCOMMENT}},
        {"Error", @"錯誤", {SCE_JSON_ERROR, SCE_JSON_STRINGEOL}},
    },
    python = {
        {"Comment", @"註解", {SCE_P_COMMENTLINE, SCE_P_COMMENTBLOCK}},
        {"Keyword", @"關鍵字", {SCE_P_WORD}},
        {"Keyword 2", @"第二組關鍵字", {SCE_P_WORD2}},
        {"Identifier", @"識別名稱", {SCE_P_IDENTIFIER}},
        {"String double quoted", @"雙引號字串", {SCE_P_STRING, SCE_P_FSTRING, SCE_P_STRINGEOL}},
        {"String single quoted", @"單引號字串", {SCE_P_CHARACTER, SCE_P_FCHARACTER}},
        {"String triple double quotes", @"三個雙引號字串", {SCE_P_TRIPLEDOUBLE, SCE_P_FTRIPLEDOUBLE}},
        {"String triple single quotes", @"三個單引號字串", {SCE_P_TRIPLE, SCE_P_FTRIPLE}},
        {"Number", @"數字", {SCE_P_NUMBER}},
        {"Operator", @"運算子", {SCE_P_OPERATOR}},
        {"Function name", @"函式名稱", {SCE_P_DEFNAME}},
        {"Class name", @"類別名稱", {SCE_P_CLASSNAME}},
        {"Decorator", @"裝飾器", {SCE_P_DECORATOR}},
    },
    html = {
        {"HTML Tag", @"HTML 標籤", {SCE_H_TAG, SCE_H_TAGEND}},
        {"HTML Unknown Tag", @"不認得的 HTML 標籤", {SCE_H_TAGUNKNOWN}},
        {"HTML Attribute", @"HTML 屬性", {SCE_H_ATTRIBUTE}},
        {"HTML Unknown Attribute", @"不認得的 HTML 屬性", {SCE_H_ATTRIBUTEUNKNOWN}},
        {"HTML Value", @"HTML 屬性值", {SCE_H_VALUE, SCE_H_NUMBER}},
        {"HTML String", @"HTML 字串", {SCE_H_DOUBLESTRING, SCE_H_SINGLESTRING}},
        {"HTML Other Inside Tag", @"標籤內的其他文字", {SCE_H_OTHER}},
        {"HTML Comment", @"HTML 註解", {SCE_H_COMMENT, SCE_H_XCCOMMENT}},
        {"HTML Entity", @"HTML 實體", {SCE_H_ENTITY}},
        {"HTML Element Text", @"HTML 內文", {SCE_H_DEFAULT}},
        {"XML Identifier", @"XML 宣告", {SCE_H_XMLSTART, SCE_H_XMLEND}},
        {"SGML", @"SGML", {SCE_H_SGML_DEFAULT, SCE_H_SGML_COMMAND}},
        {"CDATA", @"CDATA", {SCE_H_CDATA}},
        {"PHP Start Tag", @"PHP 開始標籤", {SCE_H_QUESTION}},
        {"PHP Default", @"PHP 預設", {SCE_HPHP_DEFAULT}},
        {"PHP Comment", @"PHP 註解", {SCE_HPHP_COMMENT, SCE_HPHP_COMMENTLINE}},
        {"PHP Keyword", @"PHP 關鍵字", {SCE_HPHP_WORD}},
        {"PHP String", @"PHP 雙引號字串", {SCE_HPHP_HSTRING}},
        {"PHP Simple String", @"PHP 單引號字串", {SCE_HPHP_SIMPLESTRING}},
        {"PHP Number", @"PHP 數字", {SCE_HPHP_NUMBER}},
        {"PHP Operator", @"PHP 運算子", {SCE_HPHP_OPERATOR}},
        {"PHP Variable", @"PHP 變數", {SCE_HPHP_VARIABLE}},
        {"PHP String Variable", @"PHP 字串中的變數", {SCE_HPHP_HSTRING_VARIABLE}},
        {"JS Default", @"JS 預設", {SCE_HJ_DEFAULT, SCE_HJ_START}},
        {"JS Comment", @"JS 註解", {SCE_HJ_COMMENT, SCE_HJ_COMMENTLINE, SCE_HJ_COMMENTDOC}},
        {"JS Keyword", @"JS 關鍵字", {SCE_HJ_KEYWORD}},
        {"JS Identifier", @"JS 識別名稱", {SCE_HJ_WORD}},
        {"JS String", @"JS 字串", {SCE_HJ_DOUBLESTRING, SCE_HJ_SINGLESTRING, SCE_HJ_STRINGEOL}},
        {"JS Regex", @"JS 正規表示式", {SCE_HJ_REGEX}},
        {"JS Number", @"JS 數字", {SCE_HJ_NUMBER}},
        {"JS Symbols", @"JS 符號", {SCE_HJ_SYMBOLS}},
    },
    xml = {
        {"XML Tag", @"XML 標籤", {SCE_H_TAG, SCE_H_TAGUNKNOWN, SCE_H_TAGEND}},
        {"XML Attribute", @"XML 屬性", {SCE_H_ATTRIBUTE, SCE_H_ATTRIBUTEUNKNOWN}},
        {"XML Value", @"XML 屬性值", {SCE_H_VALUE, SCE_H_NUMBER}},
        {"XML String", @"XML 字串", {SCE_H_DOUBLESTRING, SCE_H_SINGLESTRING}},
        {"XML Other Inside Tag", @"標籤內的其他文字", {SCE_H_OTHER}},
        {"XML Comment", @"XML 註解", {SCE_H_COMMENT, SCE_H_XCCOMMENT}},
        {"XML Entity", @"XML 實體", {SCE_H_ENTITY}},
        {"XML Element Text", @"XML 內文", {SCE_H_DEFAULT}},
        {"XML Identifier", @"XML 宣告", {SCE_H_XMLSTART, SCE_H_XMLEND}},
        {"SGML", @"SGML", {SCE_H_SGML_DEFAULT, SCE_H_SGML_COMMAND}},
        {"CDATA", @"CDATA", {SCE_H_CDATA}},
    },
    css = {
        {"Comment", @"註解", {SCE_CSS_COMMENT}},
        {"HTML Tag", @"HTML 標籤", {SCE_CSS_TAG}},
        {"Tag-Class", @"類別（.class）", {SCE_CSS_CLASS}},
        {"Tag-Id", @"識別碼（#id）", {SCE_CSS_ID}},
        {"Tag-Attribute", @"屬性選取器", {SCE_CSS_ATTRIBUTE}},
        {"Pseudo-class/element", @"虛擬類別與元素", {SCE_CSS_PSEUDOCLASS, SCE_CSS_EXTENDED_PSEUDOCLASS, SCE_CSS_PSEUDOELEMENT, SCE_CSS_EXTENDED_PSEUDOELEMENT}},
        {"Unknown Pseudo-class", @"不認得的虛擬類別", {SCE_CSS_UNKNOWN_PSEUDOCLASS}},
        {"CSS Property", @"CSS 屬性", {SCE_CSS_IDENTIFIER, SCE_CSS_IDENTIFIER2, SCE_CSS_IDENTIFIER3, SCE_CSS_EXTENDED_IDENTIFIER}},
        {"Unknown Property", @"不認得的 CSS 屬性", {SCE_CSS_UNKNOWN_IDENTIFIER}},
        {"String", @"字串", {SCE_CSS_DOUBLESTRING, SCE_CSS_SINGLESTRING}},
        {"Value", @"屬性值", {SCE_CSS_VALUE}},
        {"Operator", @"運算子", {SCE_CSS_OPERATOR}},
        {"Important", @"!important", {SCE_CSS_IMPORTANT}},
        {"Directive", @"@ 規則", {SCE_CSS_DIRECTIVE}},
    },
    sql = {
        {"Comment", @"註解", {SCE_SQL_COMMENT, SCE_SQL_COMMENTLINE, SCE_SQL_COMMENTDOC, SCE_SQL_COMMENTLINEDOC, SCE_SQL_COMMENTDOCKEYWORD, SCE_SQL_COMMENTDOCKEYWORDERROR}},
        {"Keyword", @"關鍵字", {SCE_SQL_WORD}},
        {"String", @"字串", {SCE_SQL_STRING, SCE_SQL_CHARACTER}},
        {"Identifier", @"識別名稱", {SCE_SQL_IDENTIFIER}},
        {"Quoted Identifier", @"加引號的識別名稱", {SCE_SQL_QUOTEDIDENTIFIER}},
        {"Number", @"數字", {SCE_SQL_NUMBER}},
        {"Operator", @"運算子", {SCE_SQL_OPERATOR}},
    },
    bash = {
        {"Comment", @"註解", {SCE_SH_COMMENTLINE}},
        {"Keyword", @"關鍵字", {SCE_SH_WORD}},
        {"Identifier", @"識別名稱", {SCE_SH_IDENTIFIER}},
        {"String", @"字串", {SCE_SH_STRING, SCE_SH_CHARACTER}},
        {"Number", @"數字", {SCE_SH_NUMBER}},
        {"Operator", @"運算子", {SCE_SH_OPERATOR}},
        {"Scalar $var", @"變數", {SCE_SH_SCALAR, SCE_SH_PARAM}},
        {"Back ticks", @"反引號指令", {SCE_SH_BACKTICKS}},
        {"Here-doc (delimiter)", @"多行輸入（Here-Doc）", {SCE_SH_HERE_DELIM, SCE_SH_HERE_Q}},
        {"Error", @"錯誤", {SCE_SH_ERROR}},
    },
    batch = {
        {"Comment", @"註解", {SCE_BAT_COMMENT}},
        {"Keyword", @"關鍵字", {SCE_BAT_WORD}},
        {"Identifier", @"識別名稱", {SCE_BAT_IDENTIFIER}},
        {"Operator", @"運算子", {SCE_BAT_OPERATOR}},
        {"Command", @"命令", {SCE_BAT_COMMAND, SCE_BAT_HIDE}},
        {"Label", @"標籤", {SCE_BAT_LABEL}},
    },
    ini = {
        {"Comment", @"註解", {SCE_PROPS_COMMENT}},
        {"Section", @"區段", {SCE_PROPS_SECTION}},
        {"Key", @"項目名稱", {SCE_PROPS_KEY}},
        {"Assignment", @"等號", {SCE_PROPS_ASSIGNMENT}},
        {"Default Value", @"預設值", {SCE_PROPS_DEFVAL}},
    },
    markdown = {
        {"Strong", @"粗體", {SCE_MARKDOWN_STRONG1}}, {"Strong 2", @"粗體 2", {SCE_MARKDOWN_STRONG2}},
        {"EM1", @"斜體", {SCE_MARKDOWN_EM1}}, {"EM2", @"斜體 2", {SCE_MARKDOWN_EM2}},
        {"Header 1", @"標題 1", {SCE_MARKDOWN_HEADER1}}, {"Header 2", @"標題 2", {SCE_MARKDOWN_HEADER2}},
        {"Header 3", @"標題 3", {SCE_MARKDOWN_HEADER3}}, {"Header 4", @"標題 4", {SCE_MARKDOWN_HEADER4}},
        {"Header 5", @"標題 5", {SCE_MARKDOWN_HEADER5}}, {"Header 6", @"標題 6", {SCE_MARKDOWN_HEADER6}},
        {"UList Item", @"項目符號", {SCE_MARKDOWN_ULIST_ITEM}}, {"OList Item", @"編號清單", {SCE_MARKDOWN_OLIST_ITEM}},
        {"Block Quote", @"引言", {SCE_MARKDOWN_BLOCKQUOTE}}, {"Strike Out", @"刪除線", {SCE_MARKDOWN_STRIKEOUT}},
        {"HRule", @"水平線", {SCE_MARKDOWN_HRULE}}, {"Link", @"連結", {SCE_MARKDOWN_LINK}},
        {"Code", @"程式碼", {SCE_MARKDOWN_CODE}}, {"Code 2", @"程式碼 2", {SCE_MARKDOWN_CODE2}}, {"Code Block", @"程式碼區塊", {SCE_MARKDOWN_CODEBK}},
    },
    makefile = {
        {"Comment", @"註解", {SCE_MAKE_COMMENT}},
        {"Identifier", @"識別名稱", {SCE_MAKE_IDENTIFIER, SCE_MAKE_IDEOL}},
        {"Operator", @"運算子", {SCE_MAKE_OPERATOR}},
        {"Target", @"目標", {SCE_MAKE_TARGET}},
        {"Preprocessor", @"前置處理指令", {SCE_MAKE_PREPROCESSOR}},
    },
    diff = {
        {"Comment", @"註解", {SCE_DIFF_COMMENT}},
        {"Command", @"命令", {SCE_DIFF_COMMAND}},
        {"Source and Destination", @"來源與目的", {SCE_DIFF_HEADER}},
        {"Position Setting", @"位置", {SCE_DIFF_POSITION}},
        {"Line Addition", @"新增的行", {SCE_DIFF_ADDED}},
        {"Line Removal", @"移除的行", {SCE_DIFF_DELETED}},
        {"Line Change", @"變更的行", {SCE_DIFF_CHANGED}},
    };
    static const std::vector<std::pair<NSString *, const std::vector<StyleGroup> *>> map = {
        {@"c", &cpp}, {@"objc", &cpp}, {@"java", &cpp}, {@"kotlin", &cpp}, {@"csharp", &cpp}, {@"js", &cpp}, {@"ts", &cpp}, {@"swift", &cpp},
        {@"json", &json}, {@"python", &python}, {@"php", &html}, {@"html", &html}, {@"xml", &xml}, {@"css", &css}, {@"sql", &sql},
        {@"bash", &bash}, {@"batch", &batch}, {@"ini", &ini}, {@"markdown", &markdown}, {@"makefile", &makefile}, {@"diff", &diff},
    };
    for (const auto &m : map) if ([m.first isEqualToString:langID]) return *m.second;
    return none;
}

// 自訂配置視窗按「預覽」時暫時使用的內容；nil＝使用已儲存的設定
static NSDictionary *gPreviewStyles, *gPreviewExtensions;
void N2SchemeSetPreview(NSDictionary *styles, NSDictionary *extensions) { gPreviewStyles = styles; gPreviewExtensions = extensions; }

static NSDictionary *CustomStyles(void) {
    return gPreviewStyles ?: [NSUserDefaults.standardUserDefaults dictionaryForKey:N2KeySyntaxStyles] ?: @{};
}
static NSDictionary *ExtensionTable(void) {
    return gPreviewExtensions ?: [NSUserDefaults.standardUserDefaults dictionaryForKey:N2KeySyntaxExtensions] ?: @{};
}
static BOOL SecondStyle(void) { return [NSUserDefaults.standardUserDefaults boolForKey:N2KeyUseSecondStyle]; }

// 第二組預設配置存在同一個區段，名稱前面加上「2nd 」（與 Windows 版相同）
static NSString *BaseKey(const StyleGroup &g, BOOL second) { return second ? [@"2nd " stringByAppendingString:@(g.key)] : @(g.key); }

static BOOL Custom(NSString *langID, NSString *key, xs::scheme::Style &out) {
    id table = CustomStyles()[langID];
    id text = [table isKindOfClass:NSDictionary.class] ? table[key] : nil;
    if (![text isKindOfClass:NSString.class]) return NO;
    out = xs::scheme::parse([text UTF8String]);
    return YES;
}

// 以自訂內容完整取代一個樣式：沒有寫的屬性回到預設樣式
static void SetStyle(ScintillaView *v, int n, const xs::scheme::Style &s) {
    const double base = [v message:SCI_STYLEGETSIZEFRACTIONAL wParam:STYLE_DEFAULT] / (double)SC_FONT_SIZE_MULTIPLIER;
    Fore(v, n, s.fore.value_or([v message:SCI_STYLEGETFORE wParam:STYLE_DEFAULT]));
    Send(v, SCI_STYLESETBACK, n, s.back.value_or([v message:SCI_STYLEGETBACK wParam:STYLE_DEFAULT]));
    Send(v, SCI_STYLESETBOLD, n, s.bold);
    Send(v, SCI_STYLESETITALIC, n, s.italic);
    Send(v, SCI_STYLESETUNDERLINE, n, s.underline);
    Send(v, SCI_STYLESETEOLFILLED, n, s.eolFilled);
    if (!s.font.empty()) Send(v, SCI_STYLESETFONT, n, (sptr_t)s.font.c_str());
    Send(v, SCI_STYLESETSIZEFRACTIONAL, n, lround(xs::scheme::resolveSize(s.size, base) * SC_FONT_SIZE_MULTIPLIER));
}

static void ApplyLexerStyles(ScintillaView *v, const LangInfo *lang, NSString *fontName, CGFloat fontSize, BOOL second);

static void ApplyCustomStyles(ScintillaView *v, const LangInfo *lang, BOOL second) {
    for (const auto &g : BaseGroups()) {
        xs::scheme::Style s;
        if (g.styles[0] < 0 || g.styles[0] == STYLE_DEFAULT || !Custom(@"text", BaseKey(g, second), s)) continue;
        SetStyle(v, g.styles[0], s);
    }
    for (const auto &g : LanguageGroups(lang->langID)) {
        xs::scheme::Style s;
        if (Custom(lang->langID, @(g.key), s)) for (int n : g.styles) SetStyle(v, n, s);
    }
}

// 沒有自訂時的選取、游標等顏色
static xs::scheme::Style SpecialDefault(int special) {
    xs::scheme::Style s;
    switch (special) {
        case kSelection: s.back = RGB(0xA8, 0xD6, 0xF5); break;
        case kWhitespace: s.fore = RGB(0xB0, 0xB0, 0xB0); s.size = "2"; break;
        case kCaretLine: s.back = RGB(0xE8, 0xF0, 0xF7); break;
        case kCaret: s.fore = RGB(0, 0, 0); s.size = "2"; break;
        case kEdge: s.fore = RGB(0xD8, 0xD8, 0xD8); break;
        case kSameText: s.fore = RGB(0xFF, 0xC8, 0x00); s.alpha = 90; break;
        case kLineSpacing: s.size = "0"; break;
        default: break;
    }
    return s;
}

void N2SyntaxApply(ScintillaView *v, NSString *langID, NSString *fontName, CGFloat fontSize, BOOL invert) {
    const LangInfo *lang = Find(langID);
    const BOOL second = SecondStyle();
    ApplyLexerStyles(v, lang, fontName, fontSize, second);
    ApplyCustomStyles(v, lang, second);

    if (invert) {
        // 所有樣式（0～255）前景、背景都反轉
        for (int st = 0; st <= STYLE_MAX; st++) {
            long fore = [v message:SCI_STYLEGETFORE wParam:st];
            long back = [v message:SCI_STYLEGETBACK wParam:st];
            Send(v, SCI_STYLESETFORE, st, fore ^ 0xFFFFFF);
            Send(v, SCI_STYLESETBACK, st, back ^ 0xFFFFFF);
        }
    }
    const long flip = invert ? 0xFFFFFF : 0;
    const auto special = [&](int n) {
        xs::scheme::Style s;
        for (const auto &g : BaseGroups()) if (g.styles[0] == n && Custom(@"text", BaseKey(g, second), s)) return s;
        return SpecialDefault(n);
    };
    const auto color = [&](const std::optional<long> &c, const std::optional<long> &fallback) { return (c ? *c : fallback.value_or(0)) ^ flip; };
    const auto size = [](const xs::scheme::Style &s, int fallback, int lo, int hi) {
        return s.size.empty() ? fallback : std::clamp(atoi(s.size.c_str()), lo, hi);
    };
    auto s = special(kCaretLine);
    Send(v, SCI_SETCARETLINEBACK, color(s.back, SpecialDefault(kCaretLine).back), 0);
    Send(v, SCI_SETCARETLINEBACKALPHA, s.alpha ? *s.alpha : SC_ALPHA_NOALPHA, 0);
    s = special(kSelection);
    Send(v, SCI_SETSELBACK, 1, color(s.back, SpecialDefault(kSelection).back));
    Send(v, SCI_SETSELFORE, s.fore.has_value(), color(s.fore, {}));
    Send(v, SCI_SETSELALPHA, s.alpha ? *s.alpha : SC_ALPHA_NOALPHA, 0);
    Send(v, SCI_SETSELEOLFILLED, s.eolFilled, 0);
    s = special(kCaret);
    Send(v, SCI_SETCARETFORE, color(s.fore, SpecialDefault(kCaret).fore), 0);
    Send(v, SCI_SETCARETWIDTH, size(s, 2, 1, 20), 0);
    s = special(kWhitespace);
    Send(v, SCI_SETWHITESPACEFORE, 1, color(s.fore, SpecialDefault(kWhitespace).fore));
    Send(v, SCI_SETWHITESPACEBACK, s.back.has_value(), color(s.back, {}));
    Send(v, SCI_SETWHITESPACESIZE, size(s, 2, 0, 5), 0);
    s = special(kEdge);
    Send(v, SCI_SETEDGECOLOUR, color(s.fore, SpecialDefault(kEdge).fore), 0);
    s = special(kLineSpacing);
    const int spacing = size(s, 0, 0, 64);
    Send(v, SCI_SETEXTRAASCENT, spacing / 2, 0);
    Send(v, SCI_SETEXTRADESCENT, spacing - spacing / 2, 0);
    s = special(kSameText);
    Send(v, SCI_INDICSETSTYLE, N2IndicatorSameText, INDIC_ROUNDBOX);
    Send(v, SCI_INDICSETFORE, N2IndicatorSameText, color(s.fore, SpecialDefault(kSameText).fore));
    Send(v, SCI_INDICSETALPHA, N2IndicatorSameText, s.alpha.value_or(90));
    Send(v, SCI_INDICSETOUTLINEALPHA, N2IndicatorSameText, 160);
    Send(v, SCI_INDICSETUNDER, N2IndicatorSameText, 1);
    // 不再整份重新上色：ApplyLexerStyles 已做過一次，之後只換顏色，樣式編號不變
}

#pragma mark - 自訂語法配色：給設定視窗與配色檔使用

NSArray<NSArray<NSString *> *> *N2SchemeGroups(NSString *langID) {
    NSMutableArray *out = [NSMutableArray array];
    if ([langID isEqualToString:@"text"]) {
        for (BOOL second : {NO, YES})
            for (const auto &g : BaseGroups())
                [out addObject:@[BaseKey(g, second), second ? [NSString stringWithFormat:N2L(@"第二組：%@"), N2L(g.title)] : N2L(g.title)]];
    } else for (const auto &g : LanguageGroups(langID)) [out addObject:@[@(g.key), N2L(g.title)]];
    return out;
}

// 內建外觀寫成樣式字串：用一個不顯示的編輯區套用預設配置後讀回來
NSString *N2SchemeDefault(NSString *langID, NSString *key) {
    static ScintillaView *probe = [[ScintillaView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    const BOOL second = [key hasPrefix:@"2nd "];
    const StyleGroup *group = nullptr;
    const BOOL base = [langID isEqualToString:@"text"];
    for (const auto &g : base ? BaseGroups() : LanguageGroups(langID)) if ([key isEqualToString:base ? BaseKey(g, second) : @(g.key)]) group = &g;
    if (!group) return @"";
    const int n = group->styles[0];
    if (n < 0) return @(xs::scheme::format(SpecialDefault(n)).c_str());
    xs::scheme::Style s;
    if (n == STYLE_DEFAULT) { s.fore = RGB(0, 0, 0); s.back = RGB(0xFF, 0xFF, 0xFF); return @(xs::scheme::format(s).c_str()); }
    NSDictionary *saved = gPreviewStyles;
    gPreviewStyles = @{};   // 預設外觀不受目前自訂的「預設樣式」影響
    ApplyLexerStyles(probe, Find(langID), @"Menlo", 13, second);
    gPreviewStyles = saved;
    const long fore = [probe message:SCI_STYLEGETFORE wParam:n], back = [probe message:SCI_STYLEGETBACK wParam:n];
    if (fore != 0) s.fore = fore;
    if (back != 0xFFFFFF) s.back = back;
    s.bold = [probe message:SCI_STYLEGETBOLD wParam:n] != 0;
    s.italic = [probe message:SCI_STYLEGETITALIC wParam:n] != 0;
    return @(xs::scheme::format(s).c_str());
}

NSString *N2SchemeDefaultExtensions(NSString *langID) { return [Find(langID)->extensions componentsJoinedByString:@"; "]; }

// 配色檔的區段名稱：Windows 版有的語法用相同名稱，Mac 版獨有的用自己的名稱
static NSString *SectionName(NSString *langID) {
    static NSDictionary *map = @{@"text": @"Default Text", @"c": @"C/C++", @"js": @"JavaScript", @"java": @"Java", @"csharp": @"C#",
        @"json": @"JSON", @"python": @"Python", @"html": @"Web Source Code", @"xml": @"XML", @"css": @"CSS Style Sheets", @"sql": @"SQL Query",
        @"bash": @"Bash Script", @"batch": @"Batch Script", @"ini": @"Configuration Files (INI)", @"markdown": @"Markdown", @"makefile": @"Makefile", @"diff": @"Diff Files"};
    return map[langID] ?: Find(langID)->name;
}

NSString *N2SchemeExport(NSDictionary *styles, NSDictionary *extensions) {
    std::vector<xs::scheme::Section> out;
    for (NSString *langID in N2SyntaxLanguageIDs()) {
        xs::scheme::Section s{SectionName(langID).UTF8String, {}};
        s.second.push_back({"FileNameExtensions", [extensions[langID] ?: N2SchemeDefaultExtensions(langID) UTF8String]});
        for (NSArray *g in N2SchemeGroups(langID)) s.second.push_back({[g[0] UTF8String], [styles[langID][g[0]] ?: N2SchemeDefault(langID, g[0]) UTF8String]});
        out.push_back(std::move(s));
    }
    return @(xs::scheme::formatIni(out).c_str());
}

NSInteger N2SchemeImport(NSString *text, NSMutableDictionary *styles, NSMutableDictionary *extensions) {
    const auto sections = xs::scheme::parseIni(text.UTF8String ?: "");
    const auto find = [&](NSString *name) -> const xs::scheme::Section * {
        for (const auto &s : sections) if ([@(s.first.c_str()) ?: @"" caseInsensitiveCompare:name] == NSOrderedSame) return &s;
        return nullptr;
    };
    NSInteger count = 0;
    for (NSString *langID in N2SyntaxLanguageIDs()) {
        const auto *section = find(SectionName(langID));
        // Windows 版沒有這個語言：使用同一個語法資源的區段（例如 Swift 使用 C/C++），副檔名不跟著改
        BOOL own = section != nullptr;
        if (!section) for (const char *name : {"c", "js", "java", "html"})
            if (N2SyntaxResourceForLanguage(@(name)) == N2SyntaxResourceForLanguage(langID)) section = find(SectionName(@(name)));
        if (!section) continue;
        NSMutableDictionary *mine = [styles[langID] mutableCopy] ?: [NSMutableDictionary dictionary];
        for (const auto &kv : section->second) {
            NSString *key = @(kv.first.c_str()), *value = @(kv.second.c_str());
            if (!key || !value) continue;
            if (own && [key isEqualToString:@"FileNameExtensions"]) {
                if (value.length) extensions[langID] = value;
                continue;
            }
            for (NSArray *g in N2SchemeGroups(langID)) if ([g[0] isEqualToString:key]) {
                NSString *clean = @(xs::scheme::format(xs::scheme::parse(value.UTF8String)).c_str());
                mine[key] = clean;
                count++;
            }
        }
        styles[langID] = mine;
    }
    return count;
}

static void ApplyLexerStyles(ScintillaView *v, const LangInfo *lang, NSString *fontName, CGFloat fontSize, BOOL second) {

    // 基本樣式：先設 STYLE_DEFAULT，再複製到所有樣式
    Send(v, SCI_STYLERESETDEFAULT, 0, 0);
    [v setStringProperty:SCI_STYLESETFONT parameter:STYLE_DEFAULT value:fontName];
    Send(v, SCI_STYLESETSIZEFRACTIONAL, STYLE_DEFAULT, (sptr_t)lround(fontSize * SC_FONT_SIZE_MULTIPLIER));
    Fore(v, STYLE_DEFAULT, RGB(0, 0, 0));
    Send(v, SCI_STYLESETBACK, STYLE_DEFAULT, RGB(0xFF, 0xFF, 0xFF));
    xs::scheme::Style base;
    if (Custom(@"text", BaseKey(BaseGroups()[0], second), base)) {   // 字型與大小由字型設定決定
        if (base.fore) Fore(v, STYLE_DEFAULT, *base.fore);
        if (base.back) Send(v, SCI_STYLESETBACK, STYLE_DEFAULT, *base.back);
        Send(v, SCI_STYLESETBOLD, STYLE_DEFAULT, base.bold);
        Send(v, SCI_STYLESETITALIC, STYLE_DEFAULT, base.italic);
        Send(v, SCI_STYLESETUNDERLINE, STYLE_DEFAULT, base.underline);
    }
    Send(v, SCI_STYLECLEARALL, 0, 0);
    Fore(v, STYLE_LINENUMBER, second ? RGB(0xFF, 0x00, 0x00) : RGB(0x80, 0x80, 0x80));   // 第二組：紅色行號（與 Windows 版相同）
    Fore(v, STYLE_INDENTGUIDE, RGB(0xC0, 0xC0, 0xC0));
    Send(v, SCI_STYLESETBACK, STYLE_LINENUMBER, RGB(0xF2, 0xF2, 0xF2));
    Fore(v, STYLE_BRACELIGHT, RGB(0xFF, 0x00, 0x00)); Bold(v, STYLE_BRACELIGHT);
    Fore(v, STYLE_CONTROLCHAR, RGB(0x80, 0x80, 0x80));

    if (!lang->lexer) {
        Send(v, SCI_SETLEXER, SCLEX_NULL, 0);
        Send(v, SCI_COLOURISE, 0, -1);
        return;
    }
    [v message:SCI_SETLEXERLANGUAGE wParam:0 lParam:(sptr_t)lang->lexer];
    for (int i = 0; i < 9; i++) Keywords(v, i, "");

    NSString *lid = lang->langID;
    if ([lid isEqualToString:@"c"]) {
        StyleCpp(v); Keywords(v, 0, kCKeywords);
    } else if ([lid isEqualToString:@"objc"]) {
        StyleCpp(v); Keywords(v, 0, kCKeywords); Keywords(v, 1, kObjCKeywords);
    } else if ([lid isEqualToString:@"java"]) {
        StyleCpp(v); Keywords(v, 0, kJavaKeywords);
    } else if ([lid isEqualToString:@"kotlin"]) {
        StyleCpp(v); Keywords(v, 0, kKotlinKeywords);
    } else if ([lid isEqualToString:@"csharp"]) {
        StyleCpp(v); Keywords(v, 0, kCSharpKeywords);
    } else if ([lid isEqualToString:@"js"]) {
        StyleCpp(v); Keywords(v, 0, kJSKeywords);
    } else if ([lid isEqualToString:@"ts"]) {
        StyleCpp(v); Keywords(v, 0, kJSKeywords); Keywords(v, 1, kTSKeywords);
    } else if ([lid isEqualToString:@"swift"]) {
        StyleCpp(v); Keywords(v, 0, kSwiftKeywords);
    } else if ([lid isEqualToString:@"json"]) {
        // 與 Windows 版 R151 的 JSON 配置相同的顏色
        Fore(v, SCE_JSON_PROPERTYNAME, RGB(0x00, 0x3A, 0x8C)); Bold(v, SCE_JSON_PROPERTYNAME);
        for (int s : {SCE_JSON_STRING, SCE_JSON_URI, SCE_JSON_COMPACTIRI}) Fore(v, s, RGB(0x00, 0x80, 0x00));
        Fore(v, SCE_JSON_NUMBER, RGB(0xA0, 0x40, 0x00));
        Fore(v, SCE_JSON_KEYWORD, RGB(0x80, 0x25, 0x80)); Bold(v, SCE_JSON_KEYWORD);
        Fore(v, SCE_JSON_ESCAPESEQUENCE, RGB(0xB0, 0x2C, 0x56)); Bold(v, SCE_JSON_ESCAPESEQUENCE);
        Fore(v, SCE_JSON_OPERATOR, kOperator);
        for (int s : {SCE_JSON_ERROR, SCE_JSON_STRINGEOL}) Send(v, SCI_STYLESETBACK, s, RGB(0xFF, 0xC0, 0xC0));
        Fore(v, SCE_JSON_LINECOMMENT, kComment); Fore(v, SCE_JSON_BLOCKCOMMENT, kComment);
        Keywords(v, 0, "false null true");
        Send(v, SCI_SETPROPERTY, (uptr_t)"lexer.json.allow.comments", (sptr_t)"1");
        Send(v, SCI_SETPROPERTY, (uptr_t)"lexer.json.escape.sequence", (sptr_t)"1");
    } else if ([lid isEqualToString:@"python"]) {
        Fore(v, SCE_P_COMMENTLINE, kComment); Fore(v, SCE_P_COMMENTBLOCK, kComment);
        Fore(v, SCE_P_NUMBER, kNumber);
        for (int s : {SCE_P_STRING, SCE_P_CHARACTER, SCE_P_TRIPLE, SCE_P_TRIPLEDOUBLE, SCE_P_FSTRING, SCE_P_FCHARACTER,
                      SCE_P_FTRIPLE, SCE_P_FTRIPLEDOUBLE, SCE_P_STRINGEOL})
            Fore(v, s, kString);
        Fore(v, SCE_P_WORD, kKeyword); Bold(v, SCE_P_WORD);
        Fore(v, SCE_P_WORD2, kKeyword2);
        Fore(v, SCE_P_DECORATOR, kPreproc);
        Fore(v, SCE_P_DEFNAME, kHeading); Bold(v, SCE_P_DEFNAME);
        Fore(v, SCE_P_CLASSNAME, kHeading); Bold(v, SCE_P_CLASSNAME);
        Fore(v, SCE_P_OPERATOR, kOperator);
        Keywords(v, 0, kPythonKeywords); Keywords(v, 1, kPythonBuiltins);
    } else if ([lid isEqualToString:@"html"] || [lid isEqualToString:@"php"]) {
        StyleHTML(v);
        Keywords(v, 0, kHTMLTags); Keywords(v, 1, kJSKeywords); Keywords(v, 4, kPHPKeywords);
    } else if ([lid isEqualToString:@"xml"]) {
        StyleHTML(v);
    } else if ([lid isEqualToString:@"css"]) {
        Fore(v, SCE_CSS_TAG, kTag); Bold(v, SCE_CSS_TAG);
        Fore(v, SCE_CSS_CLASS, kKeyword2); Fore(v, SCE_CSS_ID, kKeyword2);
        Fore(v, SCE_CSS_PSEUDOCLASS, kPreproc); Fore(v, SCE_CSS_UNKNOWN_PSEUDOCLASS, kPreproc);
        Fore(v, SCE_CSS_IDENTIFIER, kAttr); Fore(v, SCE_CSS_UNKNOWN_IDENTIFIER, kAttr);
        Fore(v, SCE_CSS_VALUE, kKeyword);
        Fore(v, SCE_CSS_COMMENT, kComment);
        Fore(v, SCE_CSS_DOUBLESTRING, kString); Fore(v, SCE_CSS_SINGLESTRING, kString);
        Fore(v, SCE_CSS_IMPORTANT, kAttr); Bold(v, SCE_CSS_IMPORTANT);
        Fore(v, SCE_CSS_DIRECTIVE, kPreproc);
        Fore(v, SCE_CSS_OPERATOR, kOperator);
        Keywords(v, 0, kCSSProps);
    } else if ([lid isEqualToString:@"sql"]) {
        for (int s : {SCE_SQL_COMMENT, SCE_SQL_COMMENTLINE, SCE_SQL_COMMENTDOC, SCE_SQL_COMMENTLINEDOC}) Fore(v, s, kComment);
        Fore(v, SCE_SQL_NUMBER, kNumber);
        Fore(v, SCE_SQL_WORD, kKeyword); Bold(v, SCE_SQL_WORD);
        Fore(v, SCE_SQL_STRING, kString); Fore(v, SCE_SQL_CHARACTER, kString);
        Fore(v, SCE_SQL_OPERATOR, kOperator);
        Keywords(v, 0, kSQLKeywords);
    } else if ([lid isEqualToString:@"bash"]) {
        Fore(v, SCE_SH_COMMENTLINE, kComment);
        Fore(v, SCE_SH_NUMBER, kNumber);
        Fore(v, SCE_SH_WORD, kKeyword); Bold(v, SCE_SH_WORD);
        Fore(v, SCE_SH_STRING, kString); Fore(v, SCE_SH_CHARACTER, kString);
        Fore(v, SCE_SH_SCALAR, kKeyword2); Fore(v, SCE_SH_PARAM, kKeyword2);
        Fore(v, SCE_SH_BACKTICKS, kPreproc);
        Fore(v, SCE_SH_HERE_DELIM, kPreproc); Fore(v, SCE_SH_HERE_Q, kString);
        Fore(v, SCE_SH_OPERATOR, kOperator);
        Keywords(v, 0, kBashKeywords);
    } else if ([lid isEqualToString:@"batch"]) {
        Fore(v, SCE_BAT_COMMENT, kComment);
        Fore(v, SCE_BAT_WORD, kKeyword); Bold(v, SCE_BAT_WORD);
        Fore(v, SCE_BAT_LABEL, kTag); Bold(v, SCE_BAT_LABEL);
        Fore(v, SCE_BAT_HIDE, kPreproc);
        Fore(v, SCE_BAT_COMMAND, kKeyword2);
        Fore(v, SCE_BAT_IDENTIFIER, kAttr);
        Fore(v, SCE_BAT_OPERATOR, kOperator);
        Keywords(v, 0, kBatchKeywords);
    } else if ([lid isEqualToString:@"ini"]) {
        Fore(v, SCE_PROPS_COMMENT, kComment);
        Fore(v, SCE_PROPS_SECTION, kHeading); Bold(v, SCE_PROPS_SECTION);
        Fore(v, SCE_PROPS_ASSIGNMENT, kOperator);
        Fore(v, SCE_PROPS_DEFVAL, kPreproc);
        Fore(v, SCE_PROPS_KEY, kKeyword);
    } else if ([lid isEqualToString:@"markdown"]) {
        for (int s : {SCE_MARKDOWN_HEADER1, SCE_MARKDOWN_HEADER2, SCE_MARKDOWN_HEADER3, SCE_MARKDOWN_HEADER4,
                      SCE_MARKDOWN_HEADER5, SCE_MARKDOWN_HEADER6}) { Fore(v, s, kHeading); Bold(v, s); }
        Bold(v, SCE_MARKDOWN_STRONG1); Bold(v, SCE_MARKDOWN_STRONG2);
        Italic(v, SCE_MARKDOWN_EM1); Italic(v, SCE_MARKDOWN_EM2);
        for (int s : {SCE_MARKDOWN_CODE, SCE_MARKDOWN_CODE2, SCE_MARKDOWN_CODEBK}) Fore(v, s, kString);
        Fore(v, SCE_MARKDOWN_LINK, kKeyword);
        Fore(v, SCE_MARKDOWN_BLOCKQUOTE, kComment);
        Fore(v, SCE_MARKDOWN_ULIST_ITEM, kPreproc); Fore(v, SCE_MARKDOWN_OLIST_ITEM, kPreproc);
        Fore(v, SCE_MARKDOWN_HRULE, kPreproc);
        Fore(v, SCE_MARKDOWN_STRIKEOUT, RGB(0x80, 0x80, 0x80));
    } else if ([lid isEqualToString:@"makefile"]) {
        Fore(v, SCE_MAKE_COMMENT, kComment);
        Fore(v, SCE_MAKE_PREPROCESSOR, kPreproc);
        Fore(v, SCE_MAKE_IDENTIFIER, kKeyword2);
        Fore(v, SCE_MAKE_OPERATOR, kOperator);
        Fore(v, SCE_MAKE_TARGET, kTag); Bold(v, SCE_MAKE_TARGET);
    } else if ([lid isEqualToString:@"diff"]) {
        Fore(v, SCE_DIFF_COMMENT, kComment);
        Fore(v, SCE_DIFF_COMMAND, kKeyword); Bold(v, SCE_DIFF_COMMAND);
        Fore(v, SCE_DIFF_HEADER, kTag); Bold(v, SCE_DIFF_HEADER);
        Fore(v, SCE_DIFF_POSITION, kPreproc);
        Fore(v, SCE_DIFF_DELETED, RGB(0xC0, 0x00, 0x00));
        Fore(v, SCE_DIFF_ADDED, RGB(0x00, 0x80, 0x00));
        Fore(v, SCE_DIFF_CHANGED, RGB(0x00, 0x60, 0xC0));
    }
    Send(v, SCI_COLOURISE, 0, -1);
}

#pragma mark - Windows 版語法資源 ID

static const struct { int resource; NSString *langID; } kSyntaxResources[] = {
    {63000, @"text"}, {63001, @"html"}, {63001, @"php"}, {63002, @"xml"}, {63003, @"css"},
    {63004, @"c"}, {63004, @"objc"}, {63004, @"swift"}, {63005, @"csharp"}, {63007, @"makefile"},
    {63010, @"js"}, {63010, @"ts"}, {63011, @"java"}, {63011, @"kotlin"}, {63015, @"ini"},
    {63016, @"batch"}, {63017, @"diff"}, {63018, @"sql"}, {63019, @"python"}, {63023, @"bash"},
    {63034, @"markdown"}, {63038, @"json"},
};

int N2SyntaxResourceForLanguage(NSString *langID) {
    for (const auto &r : kSyntaxResources) if ([r.langID isEqualToString:langID]) return r.resource;
    return 63000;
}

NSString *N2LanguageForSyntaxResource(int resource, NSString *fileName) {
    NSString *automatic = N2SyntaxLanguageForFileName(fileName);
    NSString *first = nil;
    for (const auto &r : kSyntaxResources) {
        if (r.resource != resource) continue;
        if ([r.langID isEqualToString:automatic]) return automatic;
        if (!first) first = r.langID;
    }
    return first;
}
