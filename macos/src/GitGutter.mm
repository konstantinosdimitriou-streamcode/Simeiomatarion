#import "GitGutter.h"

#import "Encoding.h"
#import "SandboxAccess.h"

NSString *NppGitExecutable(void) {
	static NSString *git;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		if (NppIsSandboxed()) {
			return;
		}
		NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithArray:@[@"/opt/homebrew/bin/git", @"/usr/local/bin/git", @"/Library/Developer/CommandLineTools/usr/bin/git"]];
		// The selected Xcode's git, found without running anything that could prompt.
		NSString *link = [[NSFileManager defaultManager] destinationOfSymbolicLinkAtPath:@"/var/db/xcode_select_link" error:nil];
		if (link.length) {
			[candidates addObject:[link stringByAppendingPathComponent:@"usr/bin/git"]];
		}
		[candidates addObject:@"/Applications/Xcode.app/Contents/Developer/usr/bin/git"];
		for (NSString *candidate in candidates) {
			if ([[NSFileManager defaultManager] isExecutableFileAtPath:candidate]) {
				git = candidate;
				break;
			}
		}
	});
	return git;
}

// Folders where git stalled once: not tried again until the app restarts.
static NSMutableSet<NSString *> *NppGitStalled(void) {
	static NSMutableSet<NSString *> *stalled;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		stalled = [NSMutableSet set];
	});
	return stalled;
}

static NSData *NppRunGit(NSArray<NSString *> *arguments, NSString *directory, int *status) {
	NSString *git = NppGitExecutable();
	if (!git || !directory.length) {
		return nil;
	}
	@synchronized (NppGitStalled()) {
		if ([NppGitStalled() containsObject:directory]) {
			return nil;
		}
	}
	NSTask *task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:git];
	task.arguments = arguments;
	task.currentDirectoryURL = [NSURL fileURLWithPath:directory isDirectory:YES];
	NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
	environment[@"GIT_OPTIONAL_LOCKS"] = @"0";
	environment[@"LC_ALL"] = @"C";
	environment[@"GIT_TERMINAL_PROMPT"] = @"0";
	task.environment = environment;
	NSPipe *output = [NSPipe pipe];
	task.standardOutput = output;
	task.standardError = [NSFileHandle fileHandleWithNullDevice];
	task.standardInput = [NSFileHandle fileHandleWithNullDevice];
	NSMutableData *buffer = [NSMutableData data];
	NSFileHandle *reader = output.fileHandleForReading;
	reader.readabilityHandler = ^(NSFileHandle *handle) {
		NSData *chunk = handle.availableData;
		@synchronized (buffer) {
			[buffer appendData:chunk];
		}
	};
	dispatch_semaphore_t finished = dispatch_semaphore_create(0);
	task.terminationHandler = ^(NSTask *ended) {
		(void)ended;
		dispatch_semaphore_signal(finished);
	};
	NSError *error = nil;
	if (![task launchAndReturnError:&error]) {
		reader.readabilityHandler = nil;
		return nil;
	}
	// git can stall, for example while macOS asks whether the app may read the
	// folder: give up rather than leave it waiting.
	if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC))) != 0) {
		[task terminate];
		reader.readabilityHandler = nil;
		@synchronized (NppGitStalled()) {
			[NppGitStalled() addObject:directory];
		}
		return nil;
	}
	reader.readabilityHandler = nil;
	NSData *rest = [reader readDataToEndOfFile];
	@synchronized (buffer) {
		[buffer appendData:rest];
	}
	if (status) {
		*status = task.terminationStatus;
	}
	return buffer;
}

NSArray<NSArray<NSNumber *> *> *NppGitParseUnifiedDiff(NSString *diff) {
	NSMutableArray<NSArray<NSNumber *> *> *changes = [NSMutableArray array];
	NSRegularExpression *hunk = [NSRegularExpression regularExpressionWithPattern:@"^@@ -([0-9]+)(?:,([0-9]+))? \\+([0-9]+)(?:,([0-9]+))? @@" options:NSRegularExpressionAnchorsMatchLines error:nil];
	for (NSTextCheckingResult *match in [hunk matchesInString:diff options:0 range:NSMakeRange(0, diff.length)]) {
		NSInteger oldCount = [match rangeAtIndex:2].location == NSNotFound ? 1 : [[diff substringWithRange:[match rangeAtIndex:2]] integerValue];
		NSInteger newStart = [[diff substringWithRange:[match rangeAtIndex:3]] integerValue];
		NSInteger newCount = [match rangeAtIndex:4].location == NSNotFound ? 1 : [[diff substringWithRange:[match rangeAtIndex:4]] integerValue];
		if (newCount == 0) {
			// Removed after line newStart (1-based): mark the line that follows.
			[changes addObject:@[@(MAX((NSInteger)0, newStart)), @(NppGitChangeDeleted)]];
			continue;
		}
		NppGitChange kind = oldCount == 0 ? NppGitChangeAdded : NppGitChangeModified;
		for (NSInteger line = newStart; line < newStart + newCount; line++) {
			[changes addObject:@[@(line - 1), @(kind)]];
		}
	}
	return changes;
}

void NppGitChangesForText(NSString *path, NSString *text, void (^done)(NSArray<NSArray<NSNumber *> *> *changes)) {
	if (!path.length || !NppGitExecutable()) {
		done(nil);
		return;
	}
	NSString *copy = [text copy] ?: @"";
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		NSArray *result = nil;
		NSString *directory = path.stringByDeletingLastPathComponent;
		int status = -1;
		NSData *head = NppRunGit(@[@"show", [@"HEAD:./" stringByAppendingString:path.lastPathComponent]], directory, &status);
		if (head && status == 0) {
			// Compare as UTF-8 text, whatever the file's own encoding.
			DecodedBuffer decoded = DecodeBuffer((const uint8_t *)head.bytes, head.length);
			NSData *headText = [NSData dataWithBytes:decoded.utf8.data() length:decoded.utf8.size()];
			NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"simeiomatarion-git-%@", NSUUID.UUID.UUIDString]];
			[[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
			NSString *before = [folder stringByAppendingPathComponent:@"head"];
			NSString *after = [folder stringByAppendingPathComponent:@"buffer"];
			if ([headText writeToFile:before atomically:NO] && [[copy dataUsingEncoding:NSUTF8StringEncoding] writeToFile:after atomically:NO]) {
				NSData *diff = NppRunGit(@[@"diff", @"--no-index", @"--no-color", @"--no-ext-diff", @"-U0", @"--", before, after], folder, &status);
				if (diff && (status == 0 || status == 1)) {
					result = NppGitParseUnifiedDiff([[NSString alloc] initWithData:diff encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:diff encoding:NSISOLatin1StringEncoding] ?: @"");
				}
			}
			[[NSFileManager defaultManager] removeItemAtPath:folder error:nil];
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			done(result);
		});
	});
}
