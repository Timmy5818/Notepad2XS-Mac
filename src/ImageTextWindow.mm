// 插入 → 圖片轉文字…（對應 Windows 版 R121～R123）：把圖片轉成中文字畫或 ASCII 文字畫
// 轉換規則沿用 core/ImageTextCore.h；圖片以 ImageIO 解碼，字元深淺以文件字型實際繪製後量測。全程在本機處理
#import "EditorExtras.h"
#import "Document.h"
#import "Localization.h"
#import "N2Common.h"
#import "Settings.h"
#import <ImageIO/ImageIO.h>
#include "ImageTextCore.h"

using namespace xs::imageText;

namespace {
const unsigned long long kFileLimit = 64ull * 1024 * 1024;

Image LoadImage(NSURL *url) {
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (!size || size.unsignedLongLongValue > kFileLimit) throw std::runtime_error(u8"圖片檔案無法讀取或超過 64 MiB。");
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) throw std::runtime_error(u8"無法解碼這個圖片。");
    // ICO 等多影像檔使用面積最大的一張；其他使用第一張
    size_t best = 0; double area = 0;
    const size_t count = MIN(CGImageSourceGetCount(src), (size_t)256);
    const BOOL icon = [@[@"ico", @"icns"] containsObject:url.pathExtension.lowercaseString];
    for (size_t i = 0; i < (icon ? count : MIN(count, (size_t)1)); i++) {
        NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, i, NULL));
        double w = [p[(id)kCGImagePropertyPixelWidth] doubleValue], h = [p[(id)kCGImagePropertyPixelHeight] doubleValue];
        if (w > 32768 || h > 32768 || w * h > 64e6) { CFRelease(src); throw std::runtime_error(u8"圖片尺寸超過限制。"); }
        if (w * h > area) { area = w * h; best = i; }
    }
    NSDictionary *opts = @{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES,   // 套用 EXIF 方向
                           (id)kCGImageSourceThumbnailMaxPixelSize: @(decodeSide)};
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, best, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!cg) throw std::runtime_error(u8"無法解碼這個圖片。");
    Image image;
    image.width = (unsigned)CGImageGetWidth(cg);
    image.height = (unsigned)CGImageGetHeight(cg);
    image.bgra.assign((size_t)image.width * image.height * 4, 255);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(image.bgra.data(), image.width, image.height, 8, image.width * 4, cs,
                                           kCGImageAlphaPremultipliedFirst | (CGBitmapInfo)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (c) {
        CGRect r = CGRectMake(0, 0, image.width, image.height);
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);   // 透明像素以白底合成
        CGContextFillRect(c, r);
        CGContextDrawImage(c, r, cg);
        CGContextRelease(c);
    }
    CGImageRelease(cg);
    if (!c) throw std::runtime_error(u8"無法解碼這個圖片。");
    validate(image);
    return image;
}

// 量測每個字元的墨色覆蓋率與字元格比例（寬／高）
std::vector<Glyph> Measure(const std::vector<std::u16string> &chars, CharacterWidth mode, double &aspect) {
    NSFont *font = [NSFont fontWithName:N2Settings.fontName size:64] ?: [NSFont userFixedPitchFontOfSize:64];
    NSDictionary *attrs = @{NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.blackColor};
    const CGFloat height = ceil([@"國Ag" sizeWithAttributes:attrs].height);
    const CGFloat cell = [(mode == CharacterWidth::half ? @"0" : @"國") sizeWithAttributes:attrs].width;
    if (cell <= 0 || height <= 0) throw std::runtime_error(u8"無法取得適合轉換的字型尺寸。");
    aspect = cell / height;
    std::vector<Glyph> out;
    const int w = (int)ceil(cell), h = (int)height;
    for (const auto &c : chars) {
        NSString *s = N2FromU16(c);
        if (mode == CharacterWidth::half && fabs([s sizeWithAttributes:attrs].width - cell) > 0.5)
            throw std::runtime_error(u8"半形模式需要等寬字型，請先更換編輯區字型。");
        std::vector<uint8_t> px((size_t)w * h, 255);
        CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
        CGContextRef ctx = CGBitmapContextCreate(px.data(), w, h, 8, w, gray, (CGBitmapInfo)kCGImageAlphaNone);
        CGColorSpaceRelease(gray);
        if (!ctx) throw std::runtime_error(u8"無法取得適合轉換的字型尺寸。");
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
        [s drawAtPoint:NSZeroPoint withAttributes:attrs];
        [NSGraphicsContext restoreGraphicsState];
        CGContextRelease(ctx);
        double ink = 0;
        for (uint8_t p : px) ink += 255 - p;
        out.push_back({c, ink / (255.0 * px.size())});
    }
    return out;
}
}

@interface N2ImageTextWindow : NSWindowController <NSTextFieldDelegate>
@end

@implementation N2ImageTextWindow {
    EditorWindowController *_editor;
    sptr_t _position;
    NSUInteger _count;
    Image _image;
    NSString *_result;
    NSString *_drafts[2];          // 全形／半形各自保留使用字元草稿
    NSInteger _mode;
    NSPopUpButton *_width;
    NSTextField *_columns, *_rows, *_chars, *_status;
    NSButton *_keep, *_invert, *_ok;
    NSImageView *_thumb;
    NSTextView *_preview;
}
static N2ImageTextWindow *gWindow;

- (instancetype)initWithEditor:(EditorWindowController *)ed {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 560) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered defer:YES];
    if ((self = [super initWithWindow:w])) {
        _editor = ed;
        _position = [ed send:SCI_GETCURRENTPOS];
        _count = ed.modificationCount;
        _drafts[0] = N2FromU16(defaultPalette(CharacterWidth::full));
        _drafts[1] = N2FromU16(defaultPalette(CharacterWidth::half));
        w.minSize = NSMakeSize(760, 460);
        [self build];
    }
    return self;
}

- (NSStackView *)row:(NSArray<NSView *> *)views { NSStackView *s = [NSStackView stackViewWithViews:views]; s.spacing = 6; return s; }

- (void)build {
    NSView *c = self.window.contentView;
    NSButton *pick = [NSButton buttonWithTitle:N2L(@"選擇圖片…") target:self action:@selector(pickImage:)];
    _width = [NSPopUpButton new];
    [_width addItemsWithTitles:@[N2L(@"全形"), N2L(@"半形")]];
    _width.target = self; _width.action = @selector(modeChanged:);
    _columns = [NSTextField textFieldWithString:@"80"]; _rows = [NSTextField textFieldWithString:@"80"];
    for (NSTextField *f in @[_columns, _rows]) { f.delegate = self; [f.widthAnchor constraintEqualToConstant:56].active = YES; }
    _keep = [NSButton checkboxWithTitle:N2L(@"保持比例並置中") target:self action:@selector(refresh:)];
    _keep.state = NSControlStateValueOn;
    _invert = [NSButton checkboxWithTitle:N2L(@"明暗反轉") target:self action:@selector(refresh:)];
    _chars = [NSTextField textFieldWithString:_drafts[0]];
    _chars.delegate = self;
    [_chars.widthAnchor constraintEqualToConstant:260].active = YES;
    NSButton *reset = [NSButton buttonWithTitle:N2L(@"還原預設字元") target:self action:@selector(resetCharacters:)];
    _thumb = [NSImageView new];
    _thumb.imageScaling = NSImageScaleProportionallyUpOrDown;
    _thumb.imageFrameStyle = NSImageFrameGrayBezel;
    [_thumb setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [_thumb setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [_thumb setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    auto label = [](NSString *zh) { return [NSTextField labelWithString:N2L(zh)]; };
    NSStackView *left = [NSStackView stackViewWithViews:@[pick, _thumb,
        [self row:@[label(N2L(@"字元寬度：")), _width]], [self row:@[label(N2L(@"寬")), _columns, label(N2L(@"高")), _rows]], _keep, _invert, label(N2L(@"使用字元：")), _chars, reset]];
    left.orientation = NSUserInterfaceLayoutOrientationVertical;
    left.alignment = NSLayoutAttributeLeading;
    left.spacing = 8;
    [_thumb.widthAnchor constraintEqualToConstant:260].active = YES;

    NSScrollView *scroll = [NSTextView scrollableTextView];
    _preview = scroll.documentView;
    _preview.editable = NO;
    _preview.richText = NO;
    _preview.horizontallyResizable = YES;
    _preview.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    _preview.textContainer.widthTracksTextView = NO;
    _preview.textContainer.containerSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    scroll.hasHorizontalScroller = YES;
    scroll.borderType = NSBezelBorder;
    _status = [NSTextField labelWithString:N2L(@"請選擇圖片。")];
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    _status.textColor = NSColor.secondaryLabelColor;
    [_status setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    _ok = [NSButton buttonWithTitle:N2L(@"確定") target:self action:@selector(insert:)];
    _ok.keyEquivalent = @"\r"; _ok.enabled = NO;
    NSButton *cancel = [NSButton buttonWithTitle:N2L(@"取消") target:self action:@selector(cancel:)];
    cancel.keyEquivalent = @"\e";
    for (NSView *v in @[left, scroll, _status, _ok, cancel]) { v.translatesAutoresizingMaskIntoConstraints = NO; [c addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [left.topAnchor constraintEqualToAnchor:c.topAnchor constant:16], [left.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:16],
        [left.bottomAnchor constraintEqualToAnchor:_ok.topAnchor constant:-12], [left.widthAnchor constraintEqualToConstant:262],
        [scroll.topAnchor constraintEqualToAnchor:left.topAnchor], [scroll.leadingAnchor constraintEqualToAnchor:left.trailingAnchor constant:14],
        [scroll.trailingAnchor constraintEqualToAnchor:c.trailingAnchor constant:-16], [scroll.bottomAnchor constraintEqualToAnchor:left.bottomAnchor],
        [_ok.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor], [_ok.bottomAnchor constraintEqualToAnchor:c.bottomAnchor constant:-14],
        [cancel.trailingAnchor constraintEqualToAnchor:_ok.leadingAnchor constant:-8], [cancel.centerYAnchor constraintEqualToAnchor:_ok.centerYAnchor],
        [_status.leadingAnchor constraintEqualToAnchor:left.leadingAnchor], [_status.centerYAnchor constraintEqualToAnchor:_ok.centerYAnchor],
        [_status.trailingAnchor constraintLessThanOrEqualToAnchor:cancel.leadingAnchor constant:-12]]];
}

- (IBAction)pickImage:(id)sender {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.allowedFileTypes = @[@"png", @"jpg", @"jpeg", @"bmp", @"ico", @"icns", @"gif", @"tif", @"tiff", @"webp", @"heic"];
    [p beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) { if (r == NSModalResponseOK && p.URL) [self useImage:p.URL.path]; }];
}

- (void)useImage:(NSString *)path {
    try {
        Image image = LoadImage([NSURL fileURLWithPath:path]);   // 失敗時保留原先的圖片與結果
        _image = std::move(image);
        _thumb.image = [[NSImage alloc] initWithContentsOfFile:path];
        [self refresh:nil];
    } catch (const std::exception &e) { [self fail:e]; }
}

- (void)fail:(const std::exception &)e { _status.stringValue = N2L([NSString stringWithUTF8String:e.what()] ?: @""); NSBeep(); }

- (IBAction)modeChanged:(id)sender {
    _drafts[_mode] = _chars.stringValue;
    _mode = _width.indexOfSelectedItem;
    _chars.stringValue = _drafts[_mode];
    [self refresh:nil];
}
- (IBAction)resetCharacters:(id)sender {
    _chars.stringValue = N2FromU16(defaultPalette(_mode ? CharacterWidth::half : CharacterWidth::full));
    [self refresh:nil];
}

- (void)controlTextDidChange:(NSNotification *)n {
    _ok.enabled = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refresh:) object:nil];
    [self performSelector:@selector(refresh:) withObject:nil afterDelay:0.2];
}

- (IBAction)refresh:(id)sender {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refresh:) object:nil];
    _result = nil;
    _ok.enabled = NO;
    if (!_image.width) { _status.stringValue = N2L(@"請選擇圖片。"); return; }
    try {
        Options o;
        o.widthMode = _mode ? CharacterWidth::half : CharacterWidth::full;
        o.columns = (unsigned)MAX(0, _columns.integerValue);
        o.rows = (unsigned)MAX(0, _rows.integerValue);
        o.keepAspect = _keep.state == NSControlStateValueOn;
        o.invert = _invert.state == NSControlStateValueOn;
        auto glyphs = Measure(characters(N2ToU16(_chars.stringValue), o.widthMode), o.widthMode, o.cellAspect);
        _result = N2FromU16(render(_image, o, glyphs, u"\n"));
        NSFont *f = [NSFont fontWithName:N2Settings.fontName size:_mode ? 6 : 5] ?: [NSFont userFixedPitchFontOfSize:6];
        _preview.font = f;
        _preview.string = _result;
        _preview.font = f;
        _status.stringValue = [NSString stringWithFormat:@"%u × %u", o.columns, o.rows];
        _ok.enabled = YES;
    } catch (const std::exception &e) { _status.stringValue = N2L([NSString stringWithUTF8String:e.what()] ?: @""); }
}

- (void)finish {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_editor.window endSheet:self.window];
    gWindow = nil;
}
- (IBAction)insert:(id)sender {
    [self refresh:nil];   // 重新驗證，不插入舊結果
    if (!_result) return;
    NSString *text = _result;
    EditorWindowController *ed = _editor;
    sptr_t pos = _position;
    NSUInteger count = _count;
    [self finish];
    dispatch_async(dispatch_get_main_queue(), ^{ [ed insertBlock:text at:pos modification:count selectResult:YES]; });
}
- (IBAction)cancel:(id)sender { [self finish]; }
@end

void N2ShowImageText(EditorWindowController *ed) {
    if (!ed || gWindow || ed.window.attachedSheet || [ed rejectIfReadOnly]) return;
    gWindow = [[N2ImageTextWindow alloc] initWithEditor:ed];
    [ed.window beginSheet:gWindow.window completionHandler:nil];
}
