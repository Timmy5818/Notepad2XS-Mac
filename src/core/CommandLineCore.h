// 命令列參數：沿用 Windows 版的字母，但開頭用「-」（macOS 的路徑以「/」開頭，不能當參數記號）
#pragma once
#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <string>
#include <vector>

namespace xs::cmdline {

struct Options {
  std::vector<std::string> files;
  std::string encoding;            // utf8、utf8bom、utf16le、utf16be、big5、gb18030、shiftjis、cp1252
  int eol = -1;                    // Scintilla：0 CRLF、1 CR、2 LF
  bool hasGoto = false;
  long line = 0, column = 1;       // line = -1：檔案結尾
  bool hasRange = false;
  long rangeStart = 0, rangeEnd = 0;   // 字元位置（由 0 起算）
  bool hasMatch = false, matchLast = false, matchRegex = false, matchEscapes = false;
  std::string match;
  bool autoReload = false, create = false, paste = false, collector = false, newWindow = false,
       menuBar = false, onTop = false, help = false, version = false;
  std::string language, title;
  bool hasFrame = false;
  double x = 0, y = 0, width = 0, height = 0;
  std::string error;               // 有誤的參數
  bool empty() const {
    return files.empty() && !paste && !collector && !menuBar && !newWindow && !onTop && !hasFrame && title.empty() &&
           language.empty() && encoding.empty() && eol < 0 && !autoReload && !hasGoto && !hasRange && !hasMatch;
  }
};

inline bool number(const std::string& s, long& out) {
  if (s.empty() || s.size() > 12) return false;
  char* end = nullptr;
  out = std::strtol(s.c_str(), &end, 10);
  return *end == 0;
}
inline std::vector<std::string> split(const std::string& s, const char* separators) {
  std::vector<std::string> out(1);
  for (char c : s) { if (std::string(separators).find(c) != std::string::npos) out.emplace_back(); else out.back() += c; }
  return out;
}

inline std::string encodingName(std::string s) {
  std::string n;
  for (char c : s) if (std::isalnum((unsigned char)c)) n += (char)std::tolower((unsigned char)c);
  if (n == "utf8") return n;
  if (n == "utf8sig" || n == "utf8bom") return "utf8bom";
  if (n == "unicode" || n == "utf16" || n == "utf16le") return "utf16le";
  if (n == "unicodebe" || n == "utf16be") return "utf16be";
  if (n == "big5" || n == "cp950" || n == "ansi" || n == "950") return "big5";
  if (n == "gb18030" || n == "gbk" || n == "gb2312" || n == "936") return "gb18030";
  if (n == "shiftjis" || n == "sjis" || n == "cp932" || n == "932") return "shiftjis";
  if (n == "windows1252" || n == "cp1252" || n == "latin1" || n == "1252") return "cp1252";
  return {};
}

inline Options parse(const std::vector<std::string>& args) {
  Options o;
  bool optionsEnded = false;
  for (std::size_t i = 0; i < args.size(); ++i) {
    const std::string& a = args[i];
    if (optionsEnded || a.size() < 2 || a[0] != '-') { if (!a.empty() && a != "-" && a != "+") o.files.push_back(a); continue; }
    if (a == "--") { optionsEnded = true; continue; }
    // 系統加上的參數（-NSDocumentRevisionsDebugMode YES、-AppleLanguages …、-psn_0_123）
    if (a.compare(0, 5, "-psn_") == 0) continue;
    if (a[1] >= 'A' && a[1] <= 'Z') { ++i; continue; }
    std::string key = a.substr(a[1] == '-' ? 2 : 1), value;
    bool inlineValue = false;
    if (const auto eq = key.find('='); eq != key.npos && a[1] == '-') { value = key.substr(eq + 1); key.resize(eq); inlineValue = true; }
    const auto need = [&]() -> bool {
      if (inlineValue) return true;
      if (i + 1 >= args.size()) { o.error = a; return false; }
      value = args[++i];
      return true;
    };
    if (key == "help") o.help = true;
    else if (key == "version") o.version = true;
    else if (key == "crlf") o.eol = 0;
    else if (key == "cr") o.eol = 1;
    else if (key == "lf") o.eol = 2;
    else if (key == "ansi" || key == "unicode" || key == "unicodebe" || key == "utf8" || key == "utf8sig") o.encoding = encodingName(key);
    else if (key == "e" || key == "encoding") { if (need() && (o.encoding = encodingName(value)).empty()) o.error = a + " " + value; }
    else if (key == "g" || key == "goto") {
      if (!need()) break;
      const auto p = split(value, ",:");
      if (p.size() > 2 || !number(p[0], o.line) || (p.size() == 2 && !number(p[1], o.column)) || (o.line < 1 && o.line != -1) || o.column < 1) o.error = a + " " + value;
      else o.hasGoto = true;
    }
    else if (key == "gs" || key == "select") {
      if (!need()) break;
      const auto p = split(value, ",:");
      if (p.size() != 2 || !number(p[0], o.rangeStart) || !number(p[1], o.rangeEnd) || o.rangeStart < 0 || o.rangeEnd < 0) o.error = a + " " + value;
      else o.hasRange = true;
    }
    else if (key == "match" || (key[0] == 'm' && key.find_first_not_of("-rb", 1) == key.npos)) {
      if (key != "match") for (char c : key.substr(1)) { if (c == '-') o.matchLast = true; if (c == 'r') o.matchRegex = true; if (c == 'b') o.matchEscapes = true; }
      if (need()) { o.match = value; o.hasMatch = !value.empty(); }
    }
    else if (key == "l") o.autoReload = true;
    else if (key == "q") o.create = true;
    else if (key == "s" || key == "language") { if (need()) o.language = value; }
    else if (key == "d") o.language = "text";
    else if (key == "h") o.language = "html";
    else if (key == "x") o.language = "xml";
    else if (key == "c") o.paste = true;
    else if (key == "b") o.collector = true;
    else if (key == "n") o.newWindow = true;
    else if (key == "r") o.newWindow = false;
    else if (key == "o") o.onTop = true;
    else if (key == "i") o.menuBar = true;
    else if (key == "t" || key == "title") { if (need()) o.title = value; }
    else if (key == "p" || key == "frame") {
      if (!need()) break;
      const auto p = split(value, ",");
      long v[4];
      if (p.size() != 4 || !number(p[0], v[0]) || !number(p[1], v[1]) || !number(p[2], v[2]) || !number(p[3], v[3]) || v[2] < 100 || v[3] < 100) o.error = a + " " + value;
      else { o.hasFrame = true; o.x = (double)v[0]; o.y = (double)v[1]; o.width = (double)v[2]; o.height = (double)v[3]; }
    }
    else if (key == "z") ++i;
    else o.error = a;
    if (!o.error.empty()) break;
  }
  return o;
}

// -mb：\n、\r、\t、\\、\xNN
inline std::string unescape(const std::string& s) {
  std::string out;
  for (std::size_t i = 0; i < s.size(); ++i) {
    if (s[i] != '\\' || i + 1 == s.size()) { out += s[i]; continue; }
    const char c = s[++i];
    if (c == 'n') out += '\n';
    else if (c == 'r') out += '\r';
    else if (c == 't') out += '\t';
    else if (c == 'x' && i + 2 < s.size() && std::isxdigit((unsigned char)s[i + 1]) && std::isxdigit((unsigned char)s[i + 2])) {
      out += (char)std::strtol(s.substr(i + 1, 2).c_str(), nullptr, 16); i += 2;
    } else out += c;
  }
  return out;
}

}  // namespace xs::cmdline
