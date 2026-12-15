#pragma once

#import <Cocoa/Cocoa.h>

// "Default App" window: lets the user make this app the one macOS opens for chosen
// kinds of text file, or hand a kind back to TextEdit. Uses only the public
// NSWorkspace API (macOS 12+), so it works the same inside the App Sandbox.
@interface NppDefaultAppsController : NSWindowController
+ (instancetype)shared;
- (void)present;
@end
