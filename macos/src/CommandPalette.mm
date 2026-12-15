#import "CommandPalette.h"

#import "Localization.h"

static NSString *const kNppPaletteRecent = @"commandPaletteRecent";

NSInteger NppPaletteScore(NSString *query, NSString *title) {
	NSStringCompareOptions fold = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
	NSString *q = [[query stringByFoldingWithOptions:fold locale:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	NSString *t = [title stringByFoldingWithOptions:fold locale:nil];
	if (q.length == 0) {
		return 1;
	}
	NSRange whole = [t rangeOfString:q];
	if (whole.location != NSNotFound) {
		// A substring match is best at the start of a word.
		BOOL wordStart = whole.location == 0 || ![NSCharacterSet.alphanumericCharacterSet characterIsMember:[t characterAtIndex:whole.location - 1]];
		return 1000 + (wordStart ? 500 : 0) - (NSInteger)MIN((NSUInteger)400, whole.location);
	}
	// Otherwise every query letter in order, preferring letters that start words.
	NSInteger score = 100;
	NSUInteger position = 0;
	NSUInteger last = NSNotFound;
	for (NSUInteger index = 0; index < q.length; index++) {
		unichar c = [q characterAtIndex:index];
		if (c == ' ') {
			continue;
		}
		NSUInteger found = NSNotFound;
		for (NSUInteger k = position; k < t.length; k++) {
			if ([t characterAtIndex:k] == c) {
				found = k;
				break;
			}
		}
		if (found == NSNotFound) {
			return 0;
		}
		BOOL wordStart = found == 0 || ![NSCharacterSet.alphanumericCharacterSet characterIsMember:[t characterAtIndex:found - 1]];
		score += wordStart ? 10 : 0;
		score += (last != NSNotFound && found == last + 1) ? 5 : 0;
		score -= (NSInteger)MIN((NSUInteger)20, found - position);
		last = found;
		position = found + 1;
	}
	return MAX((NSInteger)1, score);
}

@interface NppPaletteEntry : NSObject
@property (nonatomic, weak) NSMenuItem *item;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *shortcut;
@property (nonatomic, assign) NSInteger score;
@end

@implementation NppPaletteEntry
@end

@interface NppCommandPalette () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate>
@end

@implementation NppCommandPalette {
	NSPanel *_panel;
	NSSearchField *_field;
	NSTableView *_table;
	NSArray<NppPaletteEntry *> *_all;
	NSArray<NppPaletteEntry *> *_shown;
}

static NSString *NppShortcutText(NSMenuItem *item) {
	if (item.keyEquivalent.length == 0) {
		return @"";
	}
	NSMutableString *text = [NSMutableString string];
	NSEventModifierFlags flags = item.keyEquivalentModifierMask;
	if (flags & NSEventModifierFlagControl) [text appendString:@"⌃"];
	if (flags & NSEventModifierFlagOption) [text appendString:@"⌥"];
	if (flags & NSEventModifierFlagShift) [text appendString:@"⇧"];
	if (flags & NSEventModifierFlagCommand) [text appendString:@"⌘"];
	NSString *key = item.keyEquivalent;
	NSDictionary *names = @{@"\r": @"↩", @"\t": @"⇥", @" ": @"Space", @"\x7f": @"⌫", @"\x1b": @"⎋"};
	NSString *named = names[key];
	if (!named && key.length == 1) {
		unichar c = [key characterAtIndex:0];
		if (c == NSUpArrowFunctionKey) named = @"↑";
		else if (c == NSDownArrowFunctionKey) named = @"↓";
		else if (c == NSLeftArrowFunctionKey) named = @"←";
		else if (c == NSRightArrowFunctionKey) named = @"→";
		else if (c >= NSF1FunctionKey && c <= NSF35FunctionKey) named = [NSString stringWithFormat:@"F%d", c - NSF1FunctionKey + 1];
	}
	[text appendString:named ?: key.uppercaseString];
	return text;
}

- (void)collectFromMenu:(NSMenu *)menu path:(NSString *)path into:(NSMutableArray<NppPaletteEntry *> *)entries {
	[menu update];
	for (NSMenuItem *item in menu.itemArray) {
		if (item.isSeparatorItem || item.isHidden || item.title.length == 0) {
			continue;
		}
		NSString *itemPath = path.length ? [NSString stringWithFormat:@"%@ › %@", path, item.title] : item.title;
		if (item.hasSubmenu) {
			// The app menu's Services submenu is the system's, not ours.
			if (item.submenu == NSApp.servicesMenu) {
				continue;
			}
			[self collectFromMenu:item.submenu path:itemPath into:entries];
			continue;
		}
		if (!item.action || !item.isEnabled || item.action == NSSelectorFromString(@"showCommandPalette:")) {
			continue;
		}
		NppPaletteEntry *entry = [NppPaletteEntry new];
		entry.item = item;
		entry.title = item.title;
		entry.path = path;
		entry.shortcut = NppShortcutText(item);
		[entries addObject:entry];
	}
}

- (void)buildPanel {
	_panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 560, 360) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:YES];
	_panel.titlebarAppearsTransparent = YES;
	_panel.titleVisibility = NSWindowTitleHidden;
	_panel.movableByWindowBackground = YES;
	_panel.hidesOnDeactivate = YES;
	_panel.releasedWhenClosed = NO;
	_panel.delegate = self;
	[_panel standardWindowButton:NSWindowCloseButton].hidden = YES;
	[_panel standardWindowButton:NSWindowMiniaturizeButton].hidden = YES;
	[_panel standardWindowButton:NSWindowZoomButton].hidden = YES;
	NSVisualEffectView *background = [[NSVisualEffectView alloc] initWithFrame:_panel.contentView.bounds];
	background.material = NSVisualEffectMaterialMenu;
	background.state = NSVisualEffectStateActive;
	background.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	_panel.contentView = background;

	_field = [[NSSearchField alloc] initWithFrame:NSMakeRect(12, 318, 536, 30)];
	_field.placeholderString = NppL(@"Type a command");
	_field.font = [NSFont systemFontOfSize:15];
	_field.delegate = self;
	_field.sendsWholeSearchString = NO;
	_field.sendsSearchStringImmediately = YES;
	_field.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
	[background addSubview:_field];

	NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 560, 310)];
	scroll.hasVerticalScroller = YES;
	scroll.drawsBackground = NO;
	scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	_table = [[NSTableView alloc] initWithFrame:scroll.bounds];
	_table.headerView = nil;
	_table.rowHeight = 30;
	_table.backgroundColor = NSColor.clearColor;
	_table.style = NSTableViewStyleSourceList;
	_table.dataSource = self;
	_table.delegate = self;
	_table.target = self;
	_table.doubleAction = @selector(runSelected:);
	NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"command"];
	column.resizingMask = NSTableColumnAutoresizingMask;
	column.width = scroll.contentSize.width;
	[_table addTableColumn:column];
	_table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	scroll.documentView = _table;
	[background addSubview:scroll];
	[_table sizeLastColumnToFit];
}

- (void)showForWindow:(NSWindow *)window {
	if (!_panel) {
		[self buildPanel];
	}
	NSMutableArray<NppPaletteEntry *> *entries = [NSMutableArray array];
	for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
		if (top.hasSubmenu) {
			NSString *title = top.submenu.title.length ? top.submenu.title : top.title;
			if (top == NSApp.mainMenu.itemArray.firstObject) {
				title = NSRunningApplication.currentApplication.localizedName ?: title;
			}
			[self collectFromMenu:top.submenu path:title into:entries];
		}
	}
	_all = entries;
	_field.stringValue = @"";
	[self filter];
	NSRect frame = window ? window.frame : NSScreen.mainScreen.visibleFrame;
	NSRect panelFrame = _panel.frame;
	panelFrame.origin.x = NSMidX(frame) - panelFrame.size.width / 2;
	panelFrame.origin.y = NSMaxY(frame) - panelFrame.size.height - 90;
	[_panel setFrame:panelFrame display:NO];
	[_panel makeKeyAndOrderFront:nil];
	[_panel makeFirstResponder:_field];
}

- (void)filter {
	NSString *query = _field.stringValue ?: @"";
	NSArray<NSString *> *recent = [NSUserDefaults.standardUserDefaults stringArrayForKey:kNppPaletteRecent] ?: @[];
	NSMutableArray<NppPaletteEntry *> *matches = [NSMutableArray array];
	for (NppPaletteEntry *entry in _all) {
		NSInteger score = MAX(NppPaletteScore(query, entry.title), NppPaletteScore(query, [NSString stringWithFormat:@"%@ %@", entry.path, entry.title]) / 2);
		if (score <= 0) {
			continue;
		}
		NSUInteger recentIndex = [recent indexOfObject:[NSString stringWithFormat:@"%@ › %@", entry.path, entry.title]];
		if (recentIndex != NSNotFound) {
			score += query.length ? 50 : 10000 - (NSInteger)recentIndex;
		}
		entry.score = score;
		[matches addObject:entry];
	}
	if (query.length || recent.count) {
		[matches sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NppPaletteEntry *a, NppPaletteEntry *b) {
			return a.score == b.score ? NSOrderedSame : (a.score > b.score ? NSOrderedAscending : NSOrderedDescending);
		}];
	}
	_shown = matches;
	[_table reloadData];
	if (_shown.count) {
		[_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
		[_table scrollRowToVisible:0];
	}
}

- (void)controlTextDidChange:(NSNotification *)notification {
	(void)notification;
	[self filter];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
	(void)control; (void)textView;
	NSInteger row = _table.selectedRow;
	if (selector == @selector(moveDown:) || selector == @selector(moveUp:)) {
		NSInteger next = row + (selector == @selector(moveDown:) ? 1 : -1);
		next = MAX((NSInteger)0, MIN((NSInteger)_shown.count - 1, next));
		if (_shown.count) {
			[_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)next] byExtendingSelection:NO];
			[_table scrollRowToVisible:next];
		}
		return YES;
	}
	if (selector == @selector(insertNewline:)) {
		[self runSelected:nil];
		return YES;
	}
	if (selector == @selector(cancelOperation:)) {
		[_panel orderOut:nil];
		return YES;
	}
	return NO;
}

- (void)runSelected:(id)sender {
	(void)sender;
	NSInteger row = _table.selectedRow;
	if (row < 0 || row >= (NSInteger)_shown.count) {
		return;
	}
	NppPaletteEntry *entry = _shown[row];
	NSMenuItem *item = entry.item;
	[_panel orderOut:nil];
	if (!item || !item.menu) {
		return;
	}
	NSMutableArray<NSString *> *recent = [[NSUserDefaults.standardUserDefaults stringArrayForKey:kNppPaletteRecent] ?: @[] mutableCopy];
	NSString *key = [NSString stringWithFormat:@"%@ › %@", entry.path, entry.title];
	[recent removeObject:key];
	[recent insertObject:key atIndex:0];
	if (recent.count > 12) {
		[recent removeObjectsInRange:NSMakeRange(12, recent.count - 12)];
	}
	[NSUserDefaults.standardUserDefaults setObject:recent forKey:kNppPaletteRecent];
	// Run it after the panel is gone, so the command acts on the editor window.
	dispatch_async(dispatch_get_main_queue(), ^{
		NSInteger index = [item.menu indexOfItem:item];
		if (index >= 0) {
			[item.menu performActionForItemAtIndex:index];
		}
	});
}

- (void)windowDidResignKey:(NSNotification *)notification {
	(void)notification;
	[_panel orderOut:nil];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
	(void)tableView;
	return (NSInteger)_shown.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
	(void)column;
	NSTableCellView *cell = [tableView makeViewWithIdentifier:@"paletteCell" owner:self];
	NSTextField *title;
	NSTextField *detail;
	NSTextField *shortcut;
	if (!cell) {
		cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 540, 30)];
		cell.identifier = @"paletteCell";
		title = [NSTextField labelWithString:@""];
		title.font = [NSFont systemFontOfSize:13];
		title.tag = 1;
		detail = [NSTextField labelWithString:@""];
		detail.font = [NSFont systemFontOfSize:11];
		detail.textColor = NSColor.secondaryLabelColor;
		detail.tag = 2;
		detail.lineBreakMode = NSLineBreakByTruncatingHead;
		shortcut = [NSTextField labelWithString:@""];
		shortcut.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
		shortcut.textColor = NSColor.secondaryLabelColor;
		shortcut.alignment = NSTextAlignmentRight;
		shortcut.tag = 3;
		for (NSTextField *field in @[title, detail, shortcut]) {
			field.translatesAutoresizingMaskIntoConstraints = NO;
			[cell addSubview:field];
		}
		[NSLayoutConstraint activateConstraints:@[
			[title.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:8],
			[title.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			[detail.leadingAnchor constraintEqualToAnchor:title.trailingAnchor constant:8],
			[detail.firstBaselineAnchor constraintEqualToAnchor:title.firstBaselineAnchor],
			[shortcut.leadingAnchor constraintGreaterThanOrEqualToAnchor:detail.trailingAnchor constant:8],
			[shortcut.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-10],
			[shortcut.firstBaselineAnchor constraintEqualToAnchor:title.firstBaselineAnchor],
		]];
		[title setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
		[shortcut setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
		[detail setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	} else {
		title = [cell viewWithTag:1];
		detail = [cell viewWithTag:2];
		shortcut = [cell viewWithTag:3];
	}
	NppPaletteEntry *entry = _shown[row];
	title.stringValue = entry.title;
	detail.stringValue = entry.path;
	shortcut.stringValue = entry.shortcut;
	return cell;
}

@end

NppQuickOpenKey NppQuickOpenKeyForCommand(SEL command) {
	if (command == @selector(moveUp:)) {
		return NppQuickOpenKeyUp;
	}
	if (command == @selector(moveDown:)) {
		return NppQuickOpenKeyDown;
	}
	if (command == @selector(insertNewline:) || command == @selector(insertLineBreak:) || command == @selector(insertNewlineIgnoringFieldEditor:)) {
		return NppQuickOpenKeyOpen;
	}
	if (command == @selector(cancelOperation:)) {
		return NppQuickOpenKeyClose;
	}
	return NppQuickOpenKeyNone;
}

void NppConfigureQuickOpenField(NSSearchField *field) {
	field.target = nil;
	field.action = NULL;
	field.sendsSearchStringImmediately = NO;
	field.sendsWholeSearchString = YES;
}

void NppSyncEOLMenu(NSMenu *menu, NSInteger eolMode, SEL action) {
	for (NSMenuItem *item in menu.itemArray) {
		if (item.action == action) {
			item.state = item.tag == eolMode ? NSControlStateValueOn : NSControlStateValueOff;
		}
	}
}
