#pragma once

#import <Foundation/Foundation.h>

// Lines that differ from the last commit, for the editor's gutter.
typedef NS_ENUM(NSInteger, NppGitChange) {
	NppGitChangeAdded,
	NppGitChangeModified,
	NppGitChangeDeleted, // lines were removed just before this line
};

// The git found on this Mac (Homebrew or the Command Line Tools), or nil. Never
// the /usr/bin/git shim, which offers to install the tools. Always nil in the
// App Sandbox, which cannot run it.
NSString *NppGitExecutable(void);

// Parses `git diff -U0` output into line changes: an array of @[line, kind]
// pairs with 0-based line numbers in the new text.
NSArray<NSArray<NSNumber *> *> *NppGitParseUnifiedDiff(NSString *diff);

// Compares text with the file's version in HEAD, in the background, and calls
// done on the main queue with the changes, or nil when the file is not in a
// git repository, is not tracked, or git is not available.
void NppGitChangesForText(NSString *path, NSString *text, void (^done)(NSArray<NSArray<NSNumber *> *> *changes));
