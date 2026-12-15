#pragma once

#import <Cocoa/Cocoa.h>

// A searchable list of every enabled command in the menu bar. Type part of a
// command's name (letters in order are enough), Return runs it.
@interface NppCommandPalette : NSObject
- (void)showForWindow:(NSWindow *)window;
@end

// How well query matches title: 0 for no match, higher is better. Exposed for tests.
NSInteger NppPaletteScore(NSString *query, NSString *title);

// Open Quickly: what a key command in its search field does. Typing only filters the list;
// Return opens the selected row, the arrows move the selection, Esc closes the panel.
typedef NS_ENUM(NSInteger, NppQuickOpenKey) {
	NppQuickOpenKeyNone = 0,
	NppQuickOpenKeyUp,
	NppQuickOpenKeyDown,
	NppQuickOpenKeyOpen,
	NppQuickOpenKeyClose,
};
NppQuickOpenKey NppQuickOpenKeyForCommand(SEL command);

// Sets up the Open Quickly search field so that typing never opens a result: the field sends
// no action (an NSSearchField sends its action while you type), Return is handled as a key command.
void NppConfigureQuickOpenField(NSSearchField *field);

// Ticks the item of a line-endings menu whose tag is eolMode (SC_EOL_CRLF, SC_EOL_CR, SC_EOL_LF)
// and clears the others. Only items with the given action are touched.
void NppSyncEOLMenu(NSMenu *menu, NSInteger eolMode, SEL action);
