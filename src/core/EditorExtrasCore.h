// 進階編輯指令中不碰視窗的部分：換行轉換、括號配對、標籤、對齊行
#pragma once
#include <algorithm>
#include <cctype>
#include <cstring>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace xs::extras {

// 把任何換行統一成文件的換行（mode：Scintilla SC_EOL_CRLF=0、CR=1、LF=2）
inline std::string convertEol(std::string_view text, int mode) {
  const char* eol = mode == 0 ? "\r\n" : mode == 1 ? "\r" : "\n";
  std::string out;
  out.reserve(text.size());
  for (std::size_t i = 0; i < text.size(); ++i) {
    if (text[i] == '\r') { out += eol; if (i + 1 < text.size() && text[i + 1] == '\n') ++i; }
    else if (text[i] == '\n') out += eol;
    else out += text[i];
  }
  return out;
}

// 包住 caret 的一對括號（quotes=false）或同一行的一對引號（quotes=true）
inline std::optional<std::pair<std::size_t, std::size_t>> enclosingPair(std::string_view s, std::size_t caret, bool quotes) {
  caret = std::min(caret, s.size());
  if (quotes) {
    const auto lineStart = caret == 0 ? 0 : s.find_last_of("\r\n", caret - 1) == s.npos ? 0 : s.find_last_of("\r\n", caret - 1) + 1;
    const auto lineEnd = std::min(s.find_first_of("\r\n", caret), s.size());
    // 由行首掃描，記住每一段引號的起訖；取包住游標的那一段
    for (std::size_t i = lineStart; i < lineEnd; ++i) {
      const char q = s[i];
      if (q == '\\') { ++i; continue; }
      if (q != '"' && q != '\'' && q != '`') continue;
      std::size_t end = i + 1;
      while (end < lineEnd && s[end] != q) end += s[end] == '\\' ? 2 : 1;
      if (end >= lineEnd) continue;            // 沒有結尾（例如 don't）：當成一般字元
      if (i <= caret && caret <= end + 1) return std::make_pair(i, end);
      i = end;
    }
    return std::nullopt;
  }
  static constexpr char open[] = "([{", close[] = ")]}";
  std::string stack;
  for (std::size_t i = caret; i-- > 0;) {
    if (const char* c = s[i] ? std::strchr(close, s[i]) : nullptr) stack += open[c - close];
    else if (const char* o = s[i] ? std::strchr(open, s[i]) : nullptr) {
      if (!stack.empty() && stack.back() == *o) { stack.pop_back(); continue; }
      if (!stack.empty()) continue;
      const char want = close[o - open];
      int depth = 0;
      for (std::size_t j = i; j < s.size(); ++j) {
        if (s[j] == *o) ++depth;
        else if (s[j] == want && --depth == 0) {
          if (j + 1 >= caret) return std::make_pair(i, j);
          break;
        }
      }
    }
  }
  return std::nullopt;
}

inline std::string tagName(std::string_view tag) {
  if (tag.size() < 2 || tag.front() != '<') return {};
  std::size_t i = 1;
  while (i < tag.size() && (std::isalnum((unsigned char)tag[i]) || std::strchr("-_:.", tag[i]) || (unsigned char)tag[i] >= 0x80)) ++i;
  if (i == 1 || !(std::isalpha((unsigned char)tag[1]) || tag[1] == '_' || (unsigned char)tag[1] >= 0x80)) return {};
  return std::string(tag.substr(1, i - 1));
}

// 「<div class="a">」→「</div>」；<br/>、<!-- -->、<?xml ?> 沒有結尾標籤
inline std::string closingTag(std::string_view tag) {
  if (tag.size() >= 2 && tag[tag.size() - 2] == '/') return {};
  const auto name = tagName(tag);
  return name.empty() ? std::string{} : "</" + name + ">";
}

// 剛輸入「>」時，依游標前的文字決定要補的結尾標籤；HTML 的空元素不補
inline std::string autoCloseTag(std::string_view before, bool html) {
  if (before.empty() || before.back() != '>') return {};
  std::size_t start = std::string_view::npos;
  char quote = 0;
  for (std::size_t i = before.size() - 1; i-- > 0;) {   // 往回找標籤開頭，略過屬性值
    const char c = before[i];
    if (quote) { if (c == quote) quote = 0; continue; }
    if (c == '"' || c == '\'') quote = c;
    else if (c == '>') return {};
    else if (c == '<') { start = i; break; }
  }
  if (start == std::string_view::npos) return {};
  auto close = closingTag(before.substr(start));
  if (close.empty() || !html) return close;
  std::string name = close.substr(2, close.size() - 3);
  std::transform(name.begin(), name.end(), name.begin(), [](unsigned char c) { return (char)std::tolower(c); });
  for (const char* v : {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"})
    if (name == v) return {};
  return close;
}

enum class Align { left, right, center, justify, justifyParagraph };

// 與 Windows 版 EditAlignText 相同：以選取範圍最小縮排為左界、最長行為右界，每行的空白先合併成單字
inline std::vector<std::u16string> alignLines(const std::vector<std::u16string>& lines, Align mode, int tabWidth, bool spaces) {
  const auto width = [](std::u16string_view s) {   // 全形字算兩格，對齊後才會整齊
    int w = 0;
    for (std::size_t i = 0; i < s.size(); ++i) {
      const char16_t c = s[i];
      if (c >= 0xDC00 && c <= 0xDFFF) continue;
      w += (c >= 0x1100 && c <= 0x115F) || (c >= 0x2E80 && c <= 0xA4CF) || (c >= 0xAC00 && c <= 0xD7A3) || (c >= 0xD800 && c <= 0xDBFF) ||
           (c >= 0xF900 && c <= 0xFAFF) || (c >= 0xFE30 && c <= 0xFE6F) || (c >= 0xFF00 && c <= 0xFF60) || (c >= 0xFFE0 && c <= 0xFFE6) ? 2 : 1;
    }
    return w;
  };
  struct Line { std::vector<std::u16string> words; int length = 0; };
  std::vector<Line> parsed;
  int minIndent = 1 << 20, maxEnd = 0;
  for (const auto& text : lines) {
    Line line;
    int column = 0, indent = -1;
    std::u16string word;
    for (const char16_t c : text) {
      if (c == u' ' || c == u'\t') {
        if (!word.empty()) { line.words.push_back(word); word.clear(); }
        column += c == u'\t' ? tabWidth - column % tabWidth : 1;
      } else {
        if (indent < 0) indent = column;
        word += c;
        column += width(std::u16string_view(&c, 1));
        maxEnd = std::max(maxEnd, column);
      }
    }
    if (!word.empty()) line.words.push_back(word);
    if (indent >= 0) minIndent = std::min(minIndent, indent);
    for (const auto& w : line.words) line.length += width(w);
    parsed.push_back(std::move(line));
  }
  std::vector<std::u16string> out;
  for (std::size_t i = 0; i < parsed.size(); ++i) {
    const auto& line = parsed[i];
    if (line.words.empty()) { out.emplace_back(); continue; }
    std::u16string text = spaces ? std::u16string(minIndent, u' ')
                                 : std::u16string(minIndent / tabWidth, u'\t') + std::u16string(minIndent % tabWidth, u' ');
    const int room = maxEnd - minIndent, gaps = (int)line.words.size() - 1;
    const int extra = std::max(0, room - line.length - gaps);
    if (mode == Align::right) text += std::u16string(extra, u' ');
    if (mode == Align::center) text += std::u16string(extra / 2, u' ');
    const bool lastOfParagraph = i + 1 == parsed.size() || parsed[i + 1].words.empty();
    const bool justify = gaps > 0 && (mode == Align::justify ||
        (mode == Align::justifyParagraph && (!lastOfParagraph || parsed.size() == 1 || line.length > room * 0.75)));
    for (int w = 0; w <= gaps; ++w) {
      if (w) {
        int pad = 1;
        if (justify) pad += extra / gaps + (w > gaps - extra % gaps ? 1 : 0);
        text += std::u16string(pad, u' ');
      }
      text += line.words[w];
    }
    out.push_back(std::move(text));
  }
  return out;
}

}  // namespace xs::extras
