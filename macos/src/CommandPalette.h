#pragma once

#import <Cocoa/Cocoa.h>

// A searchable list of every enabled command in the menu bar. Type part of a
// command's name (letters in order are enough), Return runs it.
@interface NppCommandPalette : NSObject
- (void)showForWindow:(NSWindow *)window;
@end

// How well query matches title: 0 for no match, higher is better. Exposed for tests.
NSInteger NppPaletteScore(NSString *query, NSString *title);
