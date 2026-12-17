#import <Foundation/Foundation.h>
#include "ExecuteCore.h"
#include <cmath>
#include <vector>
extern "C" {
#include "tinyexpr.h"
}

static std::string Format(double value, NSUInteger digits) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.locale = NSLocale.currentLocale;
    f.numberStyle = NSNumberFormatterDecimalStyle;
    f.usesGroupingSeparator = YES;
    f.minimumFractionDigits = digits;
    f.maximumFractionDigits = digits;
    f.roundingMode = NSNumberFormatterRoundHalfUp;
    NSString *s = [f stringFromNumber:@(value)];
    return s ? std::string(s.UTF8String) : std::string();
}

int N2MathBase = 0;

// 其他進位只看整數部分；負數以 32 位元（放不下時 64 位元）補數表示。超出 64 位元的值仍用十進位
static std::string FormatBase(double value, int base) {
    const double whole = std::floor(value);
    unsigned long long n = whole < 0 ? (unsigned long long)(long long)whole : (unsigned long long)whole;
    if (whole < 0 && whole >= -2147483648.0) n &= 0xFFFFFFFFull;
    static const char digits[] = "0123456789ABCDEF";
    const unsigned radix = base == 1 ? 16 : base == 2 ? 2 : 8;
    std::string s;
    do { s.insert(s.begin(), digits[n % radix]); n /= radix; } while (n);
    return s + (base == 1 ? 'h' : base == 2 ? 'b' : 'o');
}

std::string N2FormatMathAnswer(double value) {
    if (N2MathBase && std::isfinite(value) && std::fabs(value) < 9.2e18) return FormatBase(value, N2MathBase);
    if (std::floor(value) == value) return Format(value, 0);
    std::string s = Format(value, 2);
    if (s.find_first_of("123456789") == std::string::npos) s = Format(value, 6);
    return s;
}

std::optional<xs::MathEvaluation> N2EvaluateMath(std::string_view expression) {
    if (expression.empty() || expression.size() >= 4096) return std::nullopt;
    std::vector<unsigned char> buf(expression.begin(), expression.end());
    buf.push_back(0);
    double v = 0;
    if (!is_valid_expression(buf.data(), 1, &v)) return std::nullopt;
    xs::MathEvaluation e;
    e.numericValue = v;
    e.formattedAnswer = N2FormatMathAnswer(v);
    return e;
}
