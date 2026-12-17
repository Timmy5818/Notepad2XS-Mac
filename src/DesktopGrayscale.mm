// 系統沒有公開的切換函式：動態載入，找不到時回報失敗（不影響其他功能）
// 程式結束後由系統維持目前的效果，與 Windows 版相同；關閉時還原開啟前的顏色濾鏡
#import "DesktopGrayscale.h"
#include <dlfcn.h>

static NSString *const kPreviousFilter = @"DesktopGrayscalePreviousFilter";   // 開啟灰階前，正在使用的其他濾鏡種類

namespace {
const int kColorCategory = 1;   // MADisplayFilterCategoryColor
const int kGrayscaleType = 1;

struct Api {
    bool (*isGray)(void) = nullptr;
    void (*setGray)(bool) = nullptr;
    bool (*getEnabled)(int) = nullptr;
    void (*setEnabled)(int, bool) = nullptr;
    int (*getType)(int) = nullptr;
    void (*setType)(int, int) = nullptr;
    bool ok = false;
    Api() {
        void *ua = dlopen("/System/Library/PrivateFrameworks/UniversalAccess.framework/UniversalAccess", RTLD_LAZY);
        void *ma = dlopen("/System/Library/Frameworks/MediaAccessibility.framework/MediaAccessibility", RTLD_LAZY);
        if (!ua || !ma) return;
        *(void **)&isGray = dlsym(ua, "UAGrayscaleIsEnabled");
        *(void **)&setGray = dlsym(ua, "UAGrayscaleSetEnabled");
        *(void **)&getEnabled = dlsym(ma, "MADisplayFilterPrefGetCategoryEnabled");
        *(void **)&setEnabled = dlsym(ma, "MADisplayFilterPrefSetCategoryEnabled");
        *(void **)&getType = dlsym(ma, "MADisplayFilterPrefGetType");
        *(void **)&setType = dlsym(ma, "MADisplayFilterPrefSetType");
        ok = isGray && setGray && getEnabled && setEnabled && getType && setType;
    }
};
const Api &Shared() { static const Api api; return api; }
}

BOOL N2DesktopGrayscaleEnabled(void) { return Shared().ok && Shared().isGray(); }

BOOL N2ToggleDesktopGrayscale(void) {
    const Api &api = Shared();
    if (!api.ok) return NO;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (api.isGray()) {
        api.setGray(false);
        NSInteger previous = [d integerForKey:kPreviousFilter];
        if (previous > 0 && previous != kGrayscaleType) {   // 開啟前正在用其他濾鏡（例如色盲輔助）：還原
            api.setType(kColorCategory, (int)previous);
            api.setEnabled(kColorCategory, true);
        }
        [d removeObjectForKey:kPreviousFilter];
        return !api.isGray();
    }
    int type = api.getType(kColorCategory);
    if (api.getEnabled(kColorCategory) && type != kGrayscaleType) [d setInteger:type forKey:kPreviousFilter];
    else [d removeObjectForKey:kPreviousFilter];
    api.setGray(true);
    return api.isGray();
}
