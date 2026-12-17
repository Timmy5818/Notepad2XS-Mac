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
static NSString *const N2KeySyntaxStyles = @"SyntaxStyles";            // 自訂語法配色：語言 → 樣式名稱 → 樣式字串
static NSString *const N2KeySyntaxExtensions = @"SyntaxExtensions";    // 自訂關聯副檔名：語言 → "c;cpp"
static NSString *const N2KeyUseSecondStyle = @"UseSecondDefaultStyle"; // 使用第二組預設配置
static NSString *const N2KeyFontName2 = @"FontName2";
static NSString *const N2KeyFontSize2 = @"FontSize2";
static NSString *const N2KeyWrapMode = @"WrapMode";                    // 0 單字之間、1 任意字元之間
static NSString *const N2KeyWrapIndent = @"WrapIndent";                // 0～6，順序與 Windows 版相同
static NSString *const N2KeyWrapMarkBefore = @"WrapMarkBefore";        // 0 不顯示、1 文字旁、2 邊界旁
static NSString *const N2KeyWrapMarkAfter = @"WrapMarkAfter";
static NSString *const N2KeyMathBase = @"MathBase";
static NSString *const N2KeySaveBeforeTools = @"SaveBeforeRunningTools";
static NSString *const N2KeyEditWholeDocument = @"EditWordInWholeDocument";
static NSString *const N2KeyFastWordNavigation = @"AcceleratedWordNavigation";
static NSString *const N2KeyWheelMode = @"ModifierWheelMode";
static NSString *const N2KeyLanguageIndicator = @"TitleLanguageIndicator";
static NSString *const N2KeyStickyWindow = @"StickyWindowPosition";
static NSString *const N2KeyMinimizeToMenuBar = @"MinimizeToMenuBar";
static NSString *const N2KeyRememberRecent = @"RememberRecentFiles";
static NSString *const N2KeyRememberFind = @"RememberFindText";
static NSString *const N2KeySaveSettingsMode = @"SaveSettingsMode";

enum { N2HighlightOff = 0, N2HighlightWord, N2HighlightSelection, N2HighlightWordNoSelection, N2HighlightWordAndSelection };   // 醒目提示選取範圍
enum { N2EvalOff = 0, N2EvalSelection, N2EvalLine };                                  // 計算數學運算式
enum { N2ChangeNotifyOff = 0, N2ChangeNotifyAsk, N2ChangeNotifyReload };              // 檔案變更通知
enum { N2TitleName = 0, N2TitleFolder, N2TitleFull };                                 // 視窗標題
enum { N2EscNone = 0, N2EscMinimize, N2EscClose, N2EscCloseSplit };                   // Esc 鍵功能
enum { N2SaveToolsOff = 0, N2SaveToolsOn, N2SaveToolsExceptNewWindow };               // 執行工具前儲存
enum { N2WheelNormal = 0, N2WheelPage, N2WheelZoom };                                 // ⌘／⌃＋滾輪
enum { N2IndicatorOff = 0, N2IndicatorOn, N2IndicatorNonEnglish };                    // 標題列的輸入語言
enum { N2SaveSettingsAll = 0, N2SaveSettingsRecentOnly, N2SaveSettingsNone };         // 結束時儲存設定

@interface EditorWindowController (Extras)
- (NSString *)evaluatedExpressionForMode:(NSInteger)mode;
- (BOOL)insertBlock:(NSString *)text at:(sptr_t)pos modification:(NSUInteger)count selectResult:(BOOL)select;
- (void)autoCloseTag:(ScintillaView *)v;
- (void)saveOnFocusLoss;
- (void)checkFileChangedOnDisk;
- (BOOL)validateExtraItem:(NSMenuItem *)item handled:(BOOL *)handled;
@end

// 換行、算式進位、標題、視窗位置、選單列圖示、執行工具前儲存、設定管理（EditorBehavior.mm）
@interface EditorWindowController (Behavior)
- (void)applyWrapSettings:(ScintillaView *)v;
- (void)saveBeforeRunningTool:(void (^)(void))run;
- (NSString *)decoratedTitle:(NSString *)title;
- (void)setTitleExcerpt:(NSString *)text;
- (BOOL)applyStickyFrame;            // 固定視窗位置：有套用時回傳 YES
- (BOOL)validateBehaviorItem:(NSMenuItem *)item handled:(BOOL *)handled;
@property (nonatomic) BOOL alwaysAutoReload;   // 命令列 -l：這個視窗自動重新載入
@end
@interface N2EditorWindow : NSWindow           // 最小化時可改為縮到選單列
@end
void N2InstallBehavior(void);
void N2HideToMenuBar(void);
void N2BuildTitleMenu(NSMenu *menu);
void N2BuildSettingsMenu(NSMenu *menu);
void N2SettingsWillTerminate(void);            // 結束時依「結束時儲存設定」決定是否還原
BOOL N2ShouldRememberRecentFiles(void);
BOOL N2HandleModifierWheel(ScintillaView *v, NSEvent *e);

void N2ShowStyleSchemeWindow(void);            // 自訂語法配置（StyleSchemeWindow.mm）

// 命令列參數（CommandLine.mm）
BOOL N2CommandLineMain(int argc, const char *argv[]);   // 回傳 YES：已處理完，不必啟動介面
void N2CommandLineLaunched(void);
BOOL N2CommandLineOpensDocument(void);
void N2ShowCommandLineHelp(void);

void N2InstallFavoritesMenu(NSMenu *menu);
void N2InstallExtras(void);

void N2ShowImageText(EditorWindowController *editor);                  // 插入 → 圖片轉文字（ImageTextWindow.mm）
void N2BuildSystemInfoMenu(NSMenu *menu);                              // 插入 → 系統資訊（SystemInfo.mm）
void N2BuildStartMenu(NSMenu *menu);                                   // 工具 → 外部工具 → 開始（SystemInfo.mm）
