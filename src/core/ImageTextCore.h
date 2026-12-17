#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

namespace xs { namespace imageText {
constexpr unsigned maxSide = 600;
constexpr unsigned decodeSide = 1600;
enum class CharacterWidth { full, half };
inline const std::u16string &defaultPalette(CharacterWidth mode = CharacterWidth::full) {
  static const std::u16string text = u"　一二三木田回品森黑墨鬱";
  static const std::u16string ascii = u" .:-=+*#%@";
  return mode == CharacterWidth::half ? ascii : text;
}
struct Image {
  unsigned width = 0, height = 0;
  std::vector<std::uint8_t> bgra;
};
struct Glyph { std::u16string text; double ink = 0; };
struct Options {
  CharacterWidth widthMode = CharacterWidth::full;
  unsigned columns = 80, rows = 80;
  bool keepAspect = true, invert = false;
  double cellAspect = 1;
};
inline void validate(const Image &image) {
  if (!image.width || !image.height || image.width > decodeSide || image.height > decodeSide ||
      image.bgra.size() != static_cast<std::size_t>(image.width) * image.height * 4)
    throw std::runtime_error(u8"圖片資料不完整或尺寸超出限制。");
}
inline std::vector<std::u16string> characters(const std::u16string &text,
                                             CharacterWidth mode = CharacterWidth::full) {
  std::vector<std::u16string> result;
  for (std::size_t i = 0; i < text.size();) {
    const auto begin = i;
    std::uint32_t value = text[i++];
    if (value >= 0xd800 && value <= 0xdbff) {
      if (i == text.size() || text[i] < 0xdc00 || text[i] > 0xdfff)
        throw std::runtime_error(u8"使用字元包含不完整的 Unicode 字元。");
      value = 0x10000u + ((value - 0xd800u) << 10) + (text[i++] - 0xdc00u);
    } else if (value >= 0xdc00 && value <= 0xdfff)
      throw std::runtime_error(u8"使用字元包含不完整的 Unicode 字元。");
    if (value == '\t' || value == '\r' || value == '\n' ||
        (value == ' ' && mode == CharacterWidth::full)) continue;
    const bool han = (value >= 0x3400 && value <= 0x4dbf) ||
        (value >= 0x4e00 && value <= 0x9fff) || (value >= 0xf900 && value <= 0xfaff) ||
        (value >= 0x20000 && value <= 0x2fa1f) || (value >= 0x30000 && value <= 0x323af);
    if (mode == CharacterWidth::half && (value < 0x20 || value > 0x7e))
      throw std::runtime_error(u8"半形模式請使用 ASCII 英數符號或一般空白。");
    if (mode == CharacterWidth::full && !han && value != 0x3000)
      throw std::runtime_error(u8"請使用中文字或全形空白，可用一般空格分隔字元。");
    const auto glyph = text.substr(begin, i - begin);
    if (std::find(result.begin(), result.end(), glyph) == result.end()) result.push_back(glyph);
    if (result.size() > 64) throw std::runtime_error(u8"最多使用 64 個不同字元。");
  }
  if (result.size() < 2) {
    if (mode == CharacterWidth::half) throw std::runtime_error(u8"半形模式請至少輸入兩個不同的字元。");
    throw std::runtime_error(u8"請至少輸入兩個不同的中文字或全形空白。");
  }
  return result;
}
inline void flattenWhite(Image &image) {
  validate(image);
  for (std::size_t i = 0; i < image.bgra.size(); i += 4) {
    const unsigned alpha = image.bgra[i + 3];
    for (unsigned channel = 0; channel < 3; ++channel)
      image.bgra[i + channel] = static_cast<std::uint8_t>(
          (image.bgra[i + channel] * alpha + 255u * (255u - alpha) + 127u) / 255u);
    image.bgra[i + 3] = 255;
  }
}
// Apply EXIF orientation after bounded decoding. Coordinates are explicitly
// mapped so mirrored camera images and 90-degree rotations are both supported.
inline Image orient(Image image, unsigned orientation) {
  validate(image);
  if (orientation < 2 || orientation > 8) return image;
  Image out;
  const bool transpose = orientation >= 5;
  out.width = transpose ? image.height : image.width;
  out.height = transpose ? image.width : image.height;
  out.bgra.resize(image.bgra.size());
  for (unsigned y = 0; y < out.height; ++y) for (unsigned x = 0; x < out.width; ++x) {
    unsigned sx = x, sy = y;
    switch (orientation) {
    case 2: sx = image.width - 1 - x; break;
    case 3: sx = image.width - 1 - x; sy = image.height - 1 - y; break;
    case 4: sy = image.height - 1 - y; break;
    case 5: sx = y; sy = x; break;
    case 6: sx = y; sy = image.height - 1 - x; break;
    case 7: sx = image.width - 1 - y; sy = image.height - 1 - x; break;
    case 8: sx = image.width - 1 - y; sy = x; break;
    }
    const auto source = (static_cast<std::size_t>(sy) * image.width + sx) * 4;
    const auto target = (static_cast<std::size_t>(y) * out.width + x) * 4;
    std::copy_n(image.bgra.data() + source, 4, out.bgra.data() + target);
  }
  return out;
}
inline std::u16string render(const Image &image, const Options &options,
                              std::vector<Glyph> glyphs, const std::u16string &eol = u"\r\n") {
  validate(image);
  if (options.columns < 1 || options.rows < 1 || options.columns > maxSide || options.rows > maxSide)
    throw std::runtime_error(u8"寬度與高度必須介於 1 至 600 欄／列。");
  if (!std::isfinite(options.cellAspect) || options.cellAspect < 0.1 || options.cellAspect > 10)
    throw std::runtime_error(u8"無法取得適合轉換的字型尺寸。");
  if (glyphs.size() < 2 || glyphs.size() > 64) {
    if (options.widthMode == CharacterWidth::half) throw std::runtime_error(u8"半形模式請至少輸入兩個不同的字元。");
    throw std::runtime_error(u8"請至少輸入兩個不同的中文字或全形空白。");
  }
  for (const auto &g : glyphs)
    if (g.text.empty() || !std::isfinite(g.ink) || g.ink < 0 || g.ink > 1)
      throw std::runtime_error(u8"無法取得適合轉換的字型尺寸。");
  std::stable_sort(glyphs.begin(), glyphs.end(), [](const Glyph &a, const Glyph &b) { return a.ink < b.ink; });
  const double span = glyphs.back().ink - glyphs.front().ink;
  if (span < 0.000001) throw std::runtime_error(u8"使用字元的深淺太接近，請更換字元或文件字型。");
  unsigned columns = options.columns, rows = options.rows;
  if (options.keepAspect) {
    const double ratio = static_cast<double>(image.width) / image.height / options.cellAspect;
    if (static_cast<double>(columns) / rows > ratio)
      columns = std::max(1u, std::min(columns, static_cast<unsigned>(std::floor(rows * ratio))));
    else rows = std::max(1u, std::min(rows, static_cast<unsigned>(std::floor(columns / ratio))));
  }
  const unsigned left = (options.columns - columns) / 2, top = (options.rows - rows) / 2;
  const std::size_t stride = static_cast<std::size_t>(image.width) + 1;
  std::vector<std::uint64_t> integral(stride * (image.height + 1), 0);
  for (unsigned y = 0; y < image.height; ++y) {
    std::uint64_t row = 0;
    for (unsigned x = 0; x < image.width; ++x) {
      const auto i = (static_cast<std::size_t>(y) * image.width + x) * 4;
      const unsigned a = image.bgra[i + 3];
      const unsigned b = (image.bgra[i] * a + 255u * (255u - a) + 127u) / 255u;
      const unsigned g = (image.bgra[i + 1] * a + 255u * (255u - a) + 127u) / 255u;
      const unsigned r = (image.bgra[i + 2] * a + 255u * (255u - a) + 127u) / 255u;
      row += (54u * r + 183u * g + 19u * b + 128u) / 256u;
      integral[(y + 1) * stride + x + 1] = integral[y * stride + x + 1] + row;
    }
  }
  std::u16string result;
  result.reserve(static_cast<std::size_t>(options.columns * 2 + 2) * options.rows);
  for (unsigned y = 0; y < options.rows; ++y) {
    for (unsigned x = 0; x < options.columns; ++x) {
      if (x < left || x >= left + columns || y < top || y >= top + rows) {
        result += options.widthMode == CharacterWidth::half ? u' ' : u'　';
        continue;
      }
      const unsigned cx = x - left, cy = y - top;
      const unsigned x0 = cx * image.width / columns, y0 = cy * image.height / rows;
      const unsigned x1 = std::max(x0 + 1, (cx + 1) * image.width / columns);
      const unsigned y1 = std::max(y0 + 1, (cy + 1) * image.height / rows);
      const auto sum = integral[y1 * stride + x1] + integral[y0 * stride + x0] -
                       integral[y1 * stride + x0] - integral[y0 * stride + x1];
      const double light = static_cast<double>(sum) / ((x1 - x0) * (y1 - y0) * 255.0);
      const double target = glyphs.front().ink + (options.invert ? light : 1 - light) * span;
      const auto best = std::min_element(glyphs.begin(), glyphs.end(), [&](const Glyph &a, const Glyph &b) {
        return std::abs(a.ink - target) < std::abs(b.ink - target);
      });
      result += best->text;
    }
    if (y + 1 < options.rows) result += eol;
  }
  return result;
}
}} // namespace xs::imageText
