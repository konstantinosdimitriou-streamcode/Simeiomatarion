#import "DefaultApps.h"
#import "Localization.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// One row of the window: a kind of file and the content types macOS files it under.
// Each type is set on its own: a default for public.plain-text does not reach .json,
// .py or .md, which have types of their own. HTML is left out on purpose, so web
// pages keep opening in the browser.
static NSArray<NSDictionary *> *NppDefaultAppKinds(void) {
	return @[
		@{@"name": @"Plain text", @"examples": @".txt", @"types": @[@"public.plain-text", @"public.utf8-plain-text", @"public.utf16-plain-text"]},
		@{@"name": @"Logs", @"examples": @".log", @"types": @[@"com.apple.log", @"public.log"]},
		@{@"name": @"Markdown", @"examples": @".md, .markdown", @"types": @[@"net.daringfireball.markdown"]},
		@{@"name": @"JSON", @"examples": @".json", @"types": @[@"public.json"]},
		@{@"name": @"YAML and TOML", @"examples": @".yml, .yaml, .toml", @"types": @[@"public.yaml", @"public.toml"]},
		@{@"name": @"XML", @"examples": @".xml", @"types": @[@"public.xml"]},
		@{@"name": @"CSV and TSV", @"examples": @".csv, .tsv", @"types": @[@"public.comma-separated-values-text", @"public.tab-separated-values-text"]},
		@{@"name": @"Shell scripts", @"examples": @".sh, .zsh, .bash", @"types": @[@"public.shell-script", @"public.bash-script", @"public.zsh-script"]},
		@{@"name": @"Python", @"examples": @".py", @"types": @[@"public.python-script"]},
		@{@"name": @"JavaScript and TypeScript", @"examples": @".js, .ts", @"types": @[@"com.netscape.javascript-source", @"com.microsoft.typescript"]},
		@{@"name": @"C, C++ and Objective-C", @"examples": @".c, .h, .cpp, .m", @"types": @[@"public.c-source", @"public.c-header", @"public.c-plus-plus-source", @"public.c-plus-plus-header", @"public.objective-c-source", @"public.objective-c-plus-plus-source"]},
		@{@"name": @"Swift, Java, Ruby, PHP, Perl", @"examples": @".swift, .java, .rb, .php, .pl", @"types": @[@"public.swift-source", @"com.sun.java-source", @"public.ruby-script", @"public.php-script", @"public.perl-script"]},
		@{@"name": @"CSS", @"examples": @".css", @"types": @[@"public.css"]},
		@{@"name": @"Other source code", @"examples": @"code without a kind of its own", @"types": @[@"public.source-code", @"public.script"]}
	];
}

// The content types of a row that this Mac knows. Unknown identifiers are skipped
// rather than set as dynamic types, which macOS would ignore.
static NSArray<UTType *> *NppTypesForKind(NSDictionary *kind) {
	NSMutableArray<UTType *> *types = [NSMutableArray array];
	for (NSString *identifier in kind[@"types"]) {
		UTType *type = [UTType typeWithIdentifier:identifier];
		if (type && !type.dynamic) {
			[types addObject:type];
		}
	}
	return types;
}

@interface NppDefaultAppsController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation NppDefaultAppsController {
	NSTableView *_table;
	NSTextField *_note;
	NSArray<NSDictionary *> *_kinds;
	NSMutableArray<NSNumber *> *_checked;
	NSMutableDictionary<NSNumber *, NSString *> *_handlers;
	BOOL _working;
}

+ (instancetype)shared {
	static NppDefaultAppsController *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		shared = [[NppDefaultAppsController alloc] init];
	});
	return shared;
}

- (instancetype)init {
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 700, 520) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
	window.minSize = NSMakeSize(560, 380);
	window.releasedWhenClosed = NO;
	self = [super initWithWindow:window];
	if (self) {
		_kinds = NppDefaultAppKinds();
		_checked = [NSMutableArray array];
		_handlers = [NSMutableDictionary dictionary];
		[self buildContent];
	}
	return self;
}

- (NSString *)appName {
	return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: NSProcessInfo.processInfo.processName;
}

- (void)buildContent {
	NSWindow *window = self.window;
	window.title = NppL(@"Default App for File Types");
	NSView *content = window.contentView;

	NSTextField *intro = [NSTextField wrappingLabelWithString:[NSString stringWithFormat:NppL(@"Choose the kinds of file that open in %@ when you double-click them in Finder. Unticked kinds go back to TextEdit. macOS may ask you to confirm each change."), [self appName]]];
	intro.translatesAutoresizingMaskIntoConstraints = NO;
	intro.textColor = NSColor.secondaryLabelColor;

	_table = [[NSTableView alloc] initWithFrame:NSZeroRect];
	NSArray *columns = @[
		@[@"use", @"", @28],
		@[@"kind", NppL(@"Kind"), @210],
		@[@"examples", NppL(@"Extensions"), @170],
		@[@"handler", NppL(@"Opens now with"), @200]
	];
	for (NSArray *spec in columns) {
		NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:spec[0]];
		column.title = spec[1];
		column.width = [spec[2] doubleValue];
		if ([spec[0] isEqualToString:@"use"]) {
			column.resizingMask = NSTableColumnNoResizing;
		}
		[_table addTableColumn:column];
	}
	_table.rowHeight = 26;
	_table.usesAlternatingRowBackgroundColors = YES;
	_table.style = NSTableViewStyleInset;
	_table.dataSource = self;
	_table.delegate = self;
	_table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	scroll.translatesAutoresizingMaskIntoConstraints = NO;
	scroll.hasVerticalScroller = YES;
	scroll.borderType = NSBezelBorder;
	scroll.documentView = _table;

	NSButton *all = [NSButton buttonWithTitle:NppL(@"Tick All") target:self action:@selector(tickAll:)];
	NSButton *none = [NSButton buttonWithTitle:NppL(@"Untick All") target:self action:@selector(untickAll:)];
	NSButton *apply = [NSButton buttonWithTitle:NppL(@"Apply") target:self action:@selector(apply:)];
	apply.keyEquivalent = @"\r";
	NSButton *close = [NSButton buttonWithTitle:NppL(@"Close") target:self action:@selector(closeWindow:)];
	close.keyEquivalent = @"\033";
	_note = [NSTextField labelWithString:@""];
	_note.textColor = NSColor.secondaryLabelColor;
	_note.lineBreakMode = NSLineBreakByTruncatingTail;
	for (NSView *view in @[all, none, apply, close, _note]) {
		view.translatesAutoresizingMaskIntoConstraints = NO;
		[content addSubview:view];
	}
	[content addSubview:intro];
	[content addSubview:scroll];
	[_note setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	[NSLayoutConstraint activateConstraints:@[
		[intro.topAnchor constraintEqualToAnchor:content.topAnchor constant:18],
		[intro.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
		[intro.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
		[scroll.topAnchor constraintEqualToAnchor:intro.bottomAnchor constant:12],
		[scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
		[scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
		[scroll.bottomAnchor constraintEqualToAnchor:apply.topAnchor constant:-14],
		[all.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
		[all.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-18],
		[none.leadingAnchor constraintEqualToAnchor:all.trailingAnchor constant:8],
		[none.centerYAnchor constraintEqualToAnchor:all.centerYAnchor],
		[_note.leadingAnchor constraintEqualToAnchor:none.trailingAnchor constant:12],
		[_note.centerYAnchor constraintEqualToAnchor:all.centerYAnchor],
		[_note.trailingAnchor constraintLessThanOrEqualToAnchor:close.leadingAnchor constant:-12],
		[close.centerYAnchor constraintEqualToAnchor:all.centerYAnchor],
		[apply.leadingAnchor constraintEqualToAnchor:close.trailingAnchor constant:8],
		[apply.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
		[apply.centerYAnchor constraintEqualToAnchor:all.centerYAnchor]
	]];
}

- (void)present {
	[self reload];
	[self.window center];
	[self showWindow:nil];
	[self.window makeKeyAndOrderFront:nil];
}

// Reads which app macOS uses now for each kind; a kind is ticked when this app has all of it.
- (void)reload {
	[_checked removeAllObjects];
	[_handlers removeAllObjects];
	NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
	NSURL *me = NSBundle.mainBundle.bundleURL.URLByStandardizingPath;
	for (NSUInteger row = 0; row < _kinds.count; row++) {
		NSArray<UTType *> *types = NppTypesForKind(_kinds[row]);
		BOOL mine = types.count > 0;
		NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
		for (UTType *type in types) {
			NSURL *handler = [workspace URLForApplicationToOpenContentType:type];
			if (!handler || ![handler.URLByStandardizingPath isEqual:me]) {
				mine = NO;
			}
			NSString *name = handler ? [NSFileManager.defaultManager displayNameAtPath:handler.path].stringByDeletingPathExtension : NppL(@"Nothing");
			[names addObject:name ?: @"?"];
		}
		if (types.count == 0) {
			[names addObject:NppL(@"Not known to this Mac")];
		}
		[_checked addObject:@(mine)];
		_handlers[@(row)] = [names.array componentsJoinedByString:@", "];
	}
	[_table reloadData];
	_note.stringValue = @"";
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
	(void)tableView;
	return (NSInteger)_kinds.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
	NSDictionary *kind = _kinds[(NSUInteger)row];
	NSString *identifier = tableColumn.identifier;
	if ([identifier isEqualToString:@"use"]) {
		NSButton *box = [tableView makeViewWithIdentifier:@"use.cell" owner:self];
		if (!box) {
			box = [NSButton checkboxWithTitle:@"" target:self action:@selector(toggleRow:)];
			box.identifier = @"use.cell";
		}
		box.tag = row;
		box.enabled = NppTypesForKind(kind).count > 0 && !_working;
		box.state = [_checked[(NSUInteger)row] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
		return box;
	}
	NSString *cellIdentifier = [identifier stringByAppendingString:@".cell"];
	NSTextField *label = [tableView makeViewWithIdentifier:cellIdentifier owner:self];
	if (!label) {
		label = [NSTextField labelWithString:@""];
		label.identifier = cellIdentifier;
		label.lineBreakMode = NSLineBreakByTruncatingTail;
	}
	if ([identifier isEqualToString:@"kind"]) {
		label.stringValue = NppL(kind[@"name"]);
		label.textColor = NSColor.labelColor;
	} else if ([identifier isEqualToString:@"examples"]) {
		label.stringValue = NppL(kind[@"examples"]);
		label.textColor = NSColor.secondaryLabelColor;
	} else {
		label.stringValue = _handlers[@(row)] ?: @"";
		label.textColor = [_checked[(NSUInteger)row] boolValue] ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
	}
	label.toolTip = [kind[@"types"] componentsJoinedByString:@"\n"];
	return label;
}

- (void)toggleRow:(NSButton *)sender {
	if (sender.tag >= 0 && sender.tag < (NSInteger)_checked.count) {
		_checked[(NSUInteger)sender.tag] = @(sender.state == NSControlStateValueOn);
		_note.stringValue = NppL(@"Press Apply to make the change.");
	}
}

- (void)setAll:(BOOL)value {
	for (NSUInteger row = 0; row < _checked.count; row++) {
		if (NppTypesForKind(_kinds[row]).count) {
			_checked[row] = @(value);
		}
	}
	[_table reloadData];
	_note.stringValue = NppL(@"Press Apply to make the change.");
}

- (void)tickAll:(id)sender {
	(void)sender;
	[self setAll:YES];
}

- (void)untickAll:(id)sender {
	(void)sender;
	[self setAll:NO];
}

- (void)closeWindow:(id)sender {
	(void)sender;
	[self.window close];
}

// Sets the default app type by type, one after another, then reads back what macOS kept.
- (void)apply:(id)sender {
	(void)sender;
	if (_working) {
		return;
	}
	NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
	NSURL *me = NSBundle.mainBundle.bundleURL;
	NSURL *textEdit = [workspace URLForApplicationWithBundleIdentifier:@"com.apple.TextEdit"];
	NSURL *meStandard = me.URLByStandardizingPath;
	NSMutableArray<NSArray *> *work = [NSMutableArray array];
	for (NSUInteger row = 0; row < _kinds.count; row++) {
		BOOL want = [_checked[row] boolValue];
		for (UTType *type in NppTypesForKind(_kinds[row])) {
			NSURL *current = [workspace URLForApplicationToOpenContentType:type];
			BOOL mine = current && [current.URLByStandardizingPath isEqual:meStandard];
			if (want && !mine) {
				[work addObject:@[type, me]];
			} else if (!want && mine && textEdit) {
				// Only hand back what this app holds; leave other apps' choices alone.
				[work addObject:@[type, textEdit]];
			}
		}
	}
	if (work.count == 0) {
		_note.stringValue = NppL(@"Nothing to change.");
		return;
	}
	_working = YES;
	[_table reloadData];
	_note.stringValue = NppL(@"Applying…");
	__block NSUInteger failures = 0;
	__block NSString *lastError = nil;
	__weak NppDefaultAppsController *weakSelf = self;
	__block void (^step)(NSUInteger);
	void (^next)(NSUInteger) = ^(NSUInteger index) {
		if (index >= work.count) {
			NppDefaultAppsController *strongSelf = weakSelf;
			step = nil;
			if (!strongSelf) {
				return;
			}
			strongSelf->_working = NO;
			[strongSelf reload];
			strongSelf->_note.stringValue = failures == 0
				? NppL(@"Done.")
				: [NSString stringWithFormat:@"%@ %@", NppL(@"Some kinds were not changed:"), lastError ?: @""];
			return;
		}
		NSArray *item = work[index];
		[workspace setDefaultApplicationAtURL:item[1] toOpenContentType:item[0] completionHandler:^(NSError *error) {
			dispatch_async(dispatch_get_main_queue(), ^{
				if (error) {
					failures++;
					lastError = error.localizedDescription;
				}
				if (step) {
					step(index + 1);
				}
			});
		}];
	};
	step = next;
	step(0);
}

@end
