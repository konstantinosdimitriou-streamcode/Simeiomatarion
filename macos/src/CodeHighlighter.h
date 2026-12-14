#pragma once

#import <Foundation/Foundation.h>

@class LangCatalog;

NS_ASSUME_NONNULL_BEGIN

// Colours code with the editor's own Lexilla lexers and theme, for code blocks
// in the preview. Each coloured run is a <span class="hl"> carrying its light
// and dark colours as --l and --d, so the page's stylesheet picks one and the
// same markup serves both appearances. Main thread only (it drives a hidden
// Scintilla view).
@interface NppCodeHighlighter : NSObject
- (instancetype)initWithCatalog:(LangCatalog *)catalog;
// The language for a fence tag ("python", "js", "c++", "sh", …), or nil.
- (nullable NSString *)languageForTag:(NSString *)tag;
// Escaped HTML for the code, or nil when the tag names no known language.
- (nullable NSString *)htmlForCode:(NSString *)code tag:(NSString *)tag;
@end

NS_ASSUME_NONNULL_END
