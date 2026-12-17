// 全桌面灰階（Windows 版 R172 開始選單）：切換 macOS「輔助使用 → 顯示器 → 顏色濾鏡」的灰階
#pragma once
#import <Foundation/Foundation.h>

BOOL N2DesktopGrayscaleEnabled(void);   // 直接讀系統目前的狀態
BOOL N2ToggleDesktopGrayscale(void);    // 無法切換時回傳 NO
