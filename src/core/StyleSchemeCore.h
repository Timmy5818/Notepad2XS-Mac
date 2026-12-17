// 語法配色字串與配色檔（INI）：與 Windows 版 Styles.c 相同的格式
//   font:Name; size:nn; bold; italic; underline; fore:#ffffff; back:#bbbbbb; eolfilled; alpha:nn
#pragma once
#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace xs::scheme {

struct Style {
  std::string font;           // 空字串＝沿用預設字型
  std::string size;           // "12"、"+1"、"-1"；空字串＝沿用預設大小
  std::optional<long> fore, back;   // Scintilla 的 0xBBGGRR
  std::optional<int> alpha;   // 0～255
  bool bold = false, italic = false, underline = false, eolFilled = false;
};

inline std::string trim(std::string_view s) {
  const auto a = s.find_first_not_of(" \t\r\n");
  if (a == s.npos) return {};
  return std::string(s.substr(a, s.find_last_not_of(" \t\r\n") - a + 1));
}
inline std::string lower(std::string s) {
  for (char& c : s) c = (char)std::tolower((unsigned char)c);
  return s;
}

inline std::optional<long> parseColor(std::string_view text) {
  std::string s = trim(text);
  if (!s.empty() && s[0] == '#') s.erase(0, 1);
  if (s.size() != 6 || s.find_first_not_of("0123456789abcdefABCDEF") != s.npos) return std::nullopt;
  const long v = std::strtol(s.c_str(), nullptr, 16);
  return ((v >> 16) & 0xFF) | (v & 0xFF00) | ((v & 0xFF) << 16);
}
inline std::string formatColor(long c) {
  char b[8];
  std::snprintf(b, sizeof b, "#%02lX%02lX%02lX", c & 0xFF, (c >> 8) & 0xFF, (c >> 16) & 0xFF);
  return b;
}

// 看不懂的項目略過，不影響其他項目
inline Style parse(std::string_view text) {
  Style r;
  while (!text.empty()) {
    const auto end = std::min(text.find_first_of(";,"), text.size());   // 少數 Windows 版配置用逗號分隔
    const std::string item = trim(text.substr(0, end));
    text.remove_prefix(std::min(end + 1, text.size()));
    const auto colon = item.find(':');
    const std::string key = lower(trim(std::string_view(item).substr(0, colon)));
    const std::string value = colon == item.npos ? "" : trim(std::string_view(item).substr(colon + 1));
    if (key == "font") r.font = value;
    else if (key == "size") {
      const std::string digits = !value.empty() && (value[0] == '+' || value[0] == '-') ? value.substr(1) : value;
      if (!digits.empty() && digits.size() <= 5 && digits.find_first_not_of("0123456789.") == digits.npos) r.size = value;
    }
    else if (key == "fore") r.fore = parseColor(value);
    else if (key == "back") r.back = parseColor(value);
    else if (key == "alpha") { if (!value.empty() && value.size() <= 3 && value.find_first_not_of("0123456789") == value.npos) r.alpha = std::min(255, std::atoi(value.c_str())); }
    else if (key == "bold") r.bold = true;
    else if (key == "italic") r.italic = true;
    else if (key == "underline") r.underline = true;
    else if (key == "eolfilled") r.eolFilled = true;
  }
  return r;
}

inline std::string format(const Style& s) {
  std::string out;
  const auto add = [&](const std::string& t) { if (!out.empty()) out += "; "; out += t; };
  if (!s.font.empty()) add("font:" + s.font);
  if (!s.size.empty()) add("size:" + s.size);
  if (s.bold) add("bold");
  if (s.italic) add("italic");
  if (s.underline) add("underline");
  if (s.fore) add("fore:" + formatColor(*s.fore));
  if (s.back) add("back:" + formatColor(*s.back));
  if (s.eolFilled) add("eolfilled");
  if (s.alpha) add("alpha:" + std::to_string(*s.alpha));
  return out;
}

// 相對大小（+1、-1）以預設大小計算；結果限制在 4～200
inline double resolveSize(const std::string& size, double base) {
  if (size.empty()) return base;
  const double v = std::atof(size.c_str());
  return std::clamp(size[0] == '+' || size[0] == '-' ? base + v : v, 4.0, 200.0);
}

// 只有數值、沒有標籤時也接受的 INI：依出現順序保留區段與項目
using Section = std::pair<std::string, std::vector<std::pair<std::string, std::string>>>;
inline std::vector<Section> parseIni(std::string_view text) {
  std::vector<Section> out;
  if (text.substr(0, 3) == "\xEF\xBB\xBF") text.remove_prefix(3);
  while (!text.empty()) {
    const auto end = std::min(text.find_first_of("\r\n"), text.size());
    const std::string line = trim(text.substr(0, end));
    text.remove_prefix(std::min(end + 1, text.size()));
    if (line.empty() || line[0] == ';') continue;
    if (line.front() == '[' && line.back() == ']') { out.push_back({trim(std::string_view(line).substr(1, line.size() - 2)), {}}); continue; }
    const auto eq = line.find('=');
    if (eq == line.npos || out.empty()) continue;
    out.back().second.push_back({trim(std::string_view(line).substr(0, eq)), trim(std::string_view(line).substr(eq + 1))});
  }
  return out;
}
inline std::string formatIni(const std::vector<Section>& sections) {
  std::string out;
  for (const auto& s : sections) {
    out += "[" + s.first + "]\r\n";
    for (const auto& kv : s.second) out += kv.first + "=" + kv.second + "\r\n";
    out += "\r\n";
  }
  return out;
}

// 副檔名清單「c; cpp ;.h」→ {"c","cpp","h"}（小寫、去掉重複與開頭的點）
inline std::vector<std::string> parseExtensions(std::string_view text) {
  std::vector<std::string> out;
  std::string item;
  const auto flush = [&] {
    std::string e = lower(trim(item));
    while (!e.empty() && (e[0] == '.' || e[0] == '*')) e.erase(0, 1);
    if (!e.empty() && std::find(out.begin(), out.end(), e) == out.end()) out.push_back(e);
    item.clear();
  };
  for (char c : text) { if (c == ';' || c == ',' || c == ' ') flush(); else item += c; }
  flush();
  return out;
}

}  // namespace xs::scheme
