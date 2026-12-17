// 進階編輯指令與行為設定（實作在 EditorExtras.mm）
#pragma once
#import "EditorWindowController.h"

// NSUserDefaults 鍵名
static NSString *const N2KeyHighlightMode = @"HighlightSelectionMode";
static NSString *const N2KeyEvalMode = @"EvaluateMathMode";
static NSString *const N2KeyChangeNotify = @"FileChangeNotify";
static NSString *const N2KeyTitleMode = @"WindowTitleMode";
static NSString *const N2KeyEscAction = @"EscapeAction";
static NSString *const N2KeyAutoCloseTags = @"AutoCloseTags";
static NSString *const N2KeySaveOnFocusLoss = @"SaveOnFocusLoss";
static NSString *const N2KeyRightClickCaret = @"MoveCaretOnRightClick";
static NSString *const N2KeyFavorites = @"Favorites";

enum { N2HighlightOff = 0, N2HighlightWord, N2HighlightSelection, N2HighlightWordNoSelection };   // 醒目提示選取範圍
enum { N2EvalOff = 0, N2EvalSelection, N2EvalLine };                                  // 計算數學運算式
enum { N2ChangeNotifyOff = 0, N2ChangeNotifyAsk, N2ChangeNotifyReload };              // 檔案變更通知
enum { N2TitleName = 0, N2TitleFolder, N2TitleFull };                                 // 視窗標題
enum { N2EscNone = 0, N2EscMinimize, N2EscClose, N2EscCloseSplit };                   // Esc 鍵功能

@interface EditorWindowController (Extras)
- (NSString *)evaluatedExpressionForMode:(NSInteger)mode;
- (BOOL)insertBlock:(NSString *)text at:(sptr_t)pos modification:(NSUInteger)count selectResult:(BOOL)select;
- (void)autoCloseTag:(ScintillaView *)v;
- (void)saveOnFocusLoss;
- (void)checkFileChangedOnDisk;
- (BOOL)validateExtraItem:(NSMenuItem *)item handled:(BOOL *)handled;
@end

void N2InstallFavoritesMenu(NSMenu *menu);
void N2InstallExtras(void);

void N2ShowImageText(EditorWindowController *editor);                  // 插入 → 圖片轉文字（ImageTextWindow.mm）
void N2BuildSystemInfoMenu(NSMenu *menu);                              // 插入 → 系統資訊（SystemInfo.mm）
void N2BuildStartMenu(NSMenu *menu);                                   // 工具 → 外部工具 → 開始（SystemInfo.mm）
