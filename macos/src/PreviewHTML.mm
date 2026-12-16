#import "PreviewHTML.h"

#include <limits.h>
#include <stdlib.h>

static NppCodeHighlightBlock gNppCodeHighlighter;

// A small Markdown renderer for the preview pane. It covers CommonMark's block
// and inline structure closely enough for everyday documents (READMEs, notes,
// changelogs) plus the GitHub extensions: tables, task lists, strikethrough,
// bare URL autolinks and > [!NOTE] alerts. Raw HTML is passed through; the
// preview web view runs with page JavaScript disabled.

#pragma mark - Helpers

static NSRegularExpression *NppRx(NSString *pattern) {
	static NSMutableDictionary<NSString *, NSRegularExpression *> *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cache = [NSMutableDictionary dictionary];
	});
	NSRegularExpression *rx = cache[pattern];
	if (!rx) {
		rx = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
		cache[pattern] = rx;
	}
	return rx;
}

static NSTextCheckingResult *NppMatch(NSString *pattern, NSString *text) {
	return [NppRx(pattern) firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
}

static NSString *NppGroup(NSTextCheckingResult *match, NSString *text, NSUInteger group) {
	NSRange range = [match rangeAtIndex:group];
	return range.location == NSNotFound ? @"" : [text substringWithRange:range];
}

static NSString *NppEscape(NSString *text) {
	NSMutableString *escaped = [NSMutableString stringWithCapacity:text.length];
	for (NSUInteger index = 0; index < text.length; index++) {
		unichar value = [text characterAtIndex:index];
		switch (value) {
		case '&': [escaped appendString:@"&amp;"]; break;
		case '<': [escaped appendString:@"&lt;"]; break;
		case '>': [escaped appendString:@"&gt;"]; break;
		case '"': [escaped appendString:@"&quot;"]; break;
		default: [escaped appendFormat:@"%C", value]; break;
		}
	}
	return escaped;
}

static BOOL NppIsSpace(unichar c) {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

static BOOL NppIsWord(unichar c) {
	return [[NSCharacterSet alphanumericCharacterSet] characterIsMember:c];
}

static BOOL NppIsASCIIPunct(unichar c) {
	return c < 128 && ispunct((int)c);
}

static NSString *NppSafeURL(NSString *url) {
	NSString *trimmed = [url stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSString *lower = trimmed.lowercaseString;
	if ([lower hasPrefix:@"javascript:"] || [lower hasPrefix:@"vbscript:"] || ([lower hasPrefix:@"data:"] && ![lower hasPrefix:@"data:image/"])) {
		return @"#";
	}
	return [trimmed stringByReplacingOccurrencesOfString:@" " withString:@"%20"];
}

static NSUInteger NppIndent(NSString *line) {
	NSUInteger count = 0;
	while (count < line.length && [line characterAtIndex:count] == ' ') {
		count++;
	}
	return count;
}

static BOOL NppIsBlank(NSString *line) {
	return [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0;
}

static NSString *NppStripIndent(NSString *line, NSUInteger count) {
	NSUInteger indent = MIN(NppIndent(line), count);
	return [line substringFromIndex:indent];
}

// Leading tabs become spaces (tab stops of 4), so indentation can be counted.
static NSString *NppExpandTabs(NSString *line) {
	if ([line rangeOfString:@"\t"].location == NSNotFound) {
		return line;
	}
	NSMutableString *out = [NSMutableString string];
	NSUInteger index = 0;
	for (; index < line.length; index++) {
		unichar c = [line characterAtIndex:index];
		if (c == '\t') {
			NSUInteger pad = 4 - (out.length % 4);
			for (NSUInteger p = 0; p < pad; p++) {
				[out appendString:@" "];
			}
		} else if (c == ' ') {
			[out appendString:@" "];
		} else {
			break;
		}
	}
	[out appendString:[line substringFromIndex:index]];
	return out;
}

#pragma mark - Context

@interface NppMarkdownContext : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *references;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *slugs;
@end

@implementation NppMarkdownContext
- (instancetype)init {
	if ((self = [super init])) {
		_references = [NSMutableDictionary dictionary];
		_slugs = [NSMutableDictionary dictionary];
	}
	return self;
}
@end

static NSString *NppReferenceKey(NSString *label) {
	NSArray<NSString *> *parts = [label.lowercaseString componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	parts = [parts filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
	return [parts componentsJoinedByString:@" "];
}

static NSString *NppHeadingSlug(NSString *text, NppMarkdownContext *context) {
	NSString *plain = [NppRx(@"<[^>]+>") stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@""];
	NSMutableString *slug = [NSMutableString string];
	for (NSUInteger index = 0; index < plain.length; index++) {
		unichar c = [plain characterAtIndex:index];
		if (NppIsWord(c) || c == '-' || c == '_') {
			[slug appendString:[[NSString stringWithCharacters:&c length:1] lowercaseString]];
		} else if (c == ' ') {
			[slug appendString:@"-"];
		}
	}
	NSInteger seen = context.slugs[slug].integerValue;
	context.slugs[slug] = @(seen + 1);
	return seen ? [NSString stringWithFormat:@"%@-%ld", slug, (long)seen] : slug;
}

#pragma mark - Inline

static NSString *NppInline(NSString *text, NppMarkdownContext *context);

// For a backtick run starting at index, the index just past the matching
// closing run, or NSNotFound.
static NSUInteger NppCodeSpanEnd(NSString *text, NSUInteger index, NSUInteger *runOut) {
	NSUInteger run = 0;
	while (index + run < text.length && [text characterAtIndex:index + run] == '`') {
		run++;
	}
	NSUInteger cursor = index + run;
	while (cursor < text.length) {
		if ([text characterAtIndex:cursor] == '`') {
			NSUInteger closing = 0;
			while (cursor + closing < text.length && [text characterAtIndex:cursor + closing] == '`') {
				closing++;
			}
			if (closing == run) {
				if (runOut) {
					*runOut = run;
				}
				return cursor + closing;
			}
			cursor += closing;
		} else {
			cursor++;
		}
	}
	return NSNotFound;
}

static NSUInteger NppMatchingBracket(NSString *text, NSUInteger open) {
	NSInteger depth = 0;
	for (NSUInteger index = open; index < text.length; index++) {
		unichar c = [text characterAtIndex:index];
		if (c == '\\') {
			index++;
			continue;
		}
		if (c == '`') {
			NSUInteger end = NppCodeSpanEnd(text, index, NULL);
			if (end != NSNotFound) {
				index = end - 1;
				continue;
			}
		}
		if (c == '[') {
			depth++;
		} else if (c == ']') {
			depth--;
			if (depth == 0) {
				return index;
			}
		}
	}
	return NSNotFound;
}

static NSString *NppUnescape(NSString *text) {
	return [NppRx(@"\\\\([!-/:-@\\[-`{-~])") stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@"$1"];
}

// Parses "(destination "title")" starting at the "(" at index.
static BOOL NppParseDestination(NSString *text, NSUInteger index, NSString **url, NSString **title, NSUInteger *end) {
	NSUInteger cursor = index + 1;
	NSUInteger length = text.length;
	while (cursor < length && NppIsSpace([text characterAtIndex:cursor])) {
		cursor++;
	}
	NSMutableString *destination = [NSMutableString string];
	if (cursor < length && [text characterAtIndex:cursor] == '<') {
		cursor++;
		while (cursor < length && [text characterAtIndex:cursor] != '>') {
			if ([text characterAtIndex:cursor] == '\n') {
				return NO;
			}
			[destination appendFormat:@"%C", [text characterAtIndex:cursor]];
			cursor++;
		}
		if (cursor >= length) {
			return NO;
		}
		cursor++;
	} else {
		NSInteger depth = 0;
		while (cursor < length) {
			unichar c = [text characterAtIndex:cursor];
			if (c == '\\' && cursor + 1 < length) {
				[destination appendFormat:@"%C%C", c, [text characterAtIndex:cursor + 1]];
				cursor += 2;
				continue;
			}
			if (NppIsSpace(c)) {
				break;
			}
			if (c == '(') {
				depth++;
			} else if (c == ')') {
				if (depth == 0) {
					break;
				}
				depth--;
			}
			[destination appendFormat:@"%C", c];
			cursor++;
		}
	}
	while (cursor < length && NppIsSpace([text characterAtIndex:cursor])) {
		cursor++;
	}
	NSString *parsedTitle = nil;
	if (cursor < length) {
		unichar opener = [text characterAtIndex:cursor];
		if (opener == '"' || opener == '\'' || opener == '(') {
			unichar closer = opener == '(' ? ')' : opener;
			NSUInteger start = cursor + 1;
			NSUInteger scan = start;
			while (scan < length && [text characterAtIndex:scan] != closer) {
				if ([text characterAtIndex:scan] == '\\') {
					scan++;
				}
				scan++;
			}
			if (scan >= length) {
				return NO;
			}
			parsedTitle = [text substringWithRange:NSMakeRange(start, scan - start)];
			cursor = scan + 1;
			while (cursor < length && NppIsSpace([text characterAtIndex:cursor])) {
				cursor++;
			}
		}
	}
	if (cursor >= length || [text characterAtIndex:cursor] != ')') {
		return NO;
	}
	*url = NppUnescape(destination);
	*title = parsedTitle ? NppUnescape(parsedTitle) : nil;
	*end = cursor + 1;
	return YES;
}

// After the "]" of a link label: inline destination, full reference
// "[ref]", collapsed "[]" or shortcut reference.
static BOOL NppResolveLink(NSString *text, NSUInteger close, NSString *label, NppMarkdownContext *context, NSString **url, NSString **title, NSUInteger *end) {
	NSUInteger after = close + 1;
	if (after < text.length && [text characterAtIndex:after] == '(') {
		if (NppParseDestination(text, after, url, title, end)) {
			return YES;
		}
	}
	NSString *key = NppReferenceKey(label);
	NSUInteger resume = after;
	if (after < text.length && [text characterAtIndex:after] == '[') {
		NSUInteger refClose = NppMatchingBracket(text, after);
		if (refClose != NSNotFound) {
			NSString *ref = [text substringWithRange:NSMakeRange(after + 1, refClose - after - 1)];
			if (ref.length) {
				key = NppReferenceKey(ref);
			}
			resume = refClose + 1;
		}
	}
	NSArray<NSString *> *definition = context.references[key];
	if (!definition) {
		return NO;
	}
	*url = definition[0];
	*title = definition.count > 1 ? definition[1] : nil;
	*end = resume;
	return YES;
}

static NSString *NppTitleAttribute(NSString *title) {
	return title.length ? [NSString stringWithFormat:@" title=\"%@\"", NppEscape(title)] : @"";
}

static NSString *NppPlainText(NSString *html) {
	return [NppRx(@"<[^>]+>") stringByReplacingMatchesInString:html options:0 range:NSMakeRange(0, html.length) withTemplate:@""];
}

static const NSUInteger NppNoMatch = NSNotFound;

// Finds the closing delimiter for emphasis made of `count` copies of `marker`.
static NSUInteger NppFindCloser(NSString *text, NSUInteger from, unichar marker, NSUInteger count) {
	NSUInteger length = text.length;
	for (NSUInteger index = from; index < length; index++) {
		unichar c = [text characterAtIndex:index];
		if (c == '\\') {
			index++;
			continue;
		}
		if (c == '`') {
			NSUInteger end = NppCodeSpanEnd(text, index, NULL);
			if (end != NSNotFound) {
				index = end - 1;
				continue;
			}
		}
		if (c == '[') {
			NSUInteger close = NppMatchingBracket(text, index);
			if (close != NSNotFound) {
				index = close;
				continue;
			}
		}
		if (c != marker) {
			continue;
		}
		NSUInteger run = 0;
		while (index + run < length && [text characterAtIndex:index + run] == marker) {
			run++;
		}
		BOOL usable = count == 2 ? run >= 2 : run != 2;
		NSUInteger start = index + run - count;
		BOOL afterText = start > from && !NppIsSpace([text characterAtIndex:start - 1]);
		BOOL wordAfter = index + run < length && NppIsWord([text characterAtIndex:index + run]);
		if (usable && afterText && !(marker == '_' && wordAfter)) {
			return start;
		}
		index += run - 1;
	}
	return NppNoMatch;
}

static NSString *NppInline(NSString *text, NppMarkdownContext *context) {
	NSMutableString *out = [NSMutableString stringWithCapacity:text.length + 16];
	NSUInteger length = text.length;
	NSUInteger index = 0;
	while (index < length) {
		unichar c = [text characterAtIndex:index];
		NSRange rest = NSMakeRange(index, length - index);

		if (c == '\\' && index + 1 < length) {
			unichar next = [text characterAtIndex:index + 1];
			if (next == '\n') {
				[out appendString:@"<br>\n"];
				index += 2;
				continue;
			}
			if (NppIsASCIIPunct(next)) {
				[out appendString:NppEscape([NSString stringWithCharacters:&next length:1])];
				index += 2;
				continue;
			}
		}

		if (c == '\n') {
			NSUInteger spaces = 0;
			while (spaces < out.length && [out characterAtIndex:out.length - 1 - spaces] == ' ') {
				spaces++;
			}
			if (spaces) {
				[out deleteCharactersInRange:NSMakeRange(out.length - spaces, spaces)];
			}
			[out appendString:spaces >= 2 ? @"<br>\n" : @"\n"];
			index++;
			continue;
		}

		if (c == '`') {
			NSUInteger run = 0;
			NSUInteger end = NppCodeSpanEnd(text, index, &run);
			if (end != NSNotFound) {
				NSString *code = [text substringWithRange:NSMakeRange(index + run, end - run - index - run)];
				code = [code stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
				if (code.length >= 2 && [code hasPrefix:@" "] && [code hasSuffix:@" "] && !NppIsBlank(code)) {
					code = [code substringWithRange:NSMakeRange(1, code.length - 2)];
				}
				[out appendFormat:@"<code>%@</code>", NppEscape(code)];
				index = end;
				continue;
			}
			NSUInteger literal = 0;
			while (index + literal < length && [text characterAtIndex:index + literal] == '`') {
				literal++;
			}
			[out appendString:[text substringWithRange:NSMakeRange(index, literal)]];
			index += literal;
			continue;
		}

		BOOL image = c == '!' && index + 1 < length && [text characterAtIndex:index + 1] == '[';
		if (c == '[' || image) {
			NSUInteger open = image ? index + 1 : index;
			NSUInteger close = NppMatchingBracket(text, open);
			if (close != NSNotFound) {
				NSString *label = [text substringWithRange:NSMakeRange(open + 1, close - open - 1)];
				NSString *url = nil;
				NSString *title = nil;
				NSUInteger end = 0;
				if (NppResolveLink(text, close, label, context, &url, &title, &end)) {
					NSString *inner = NppInline(label, context);
					if (image) {
						[out appendFormat:@"<img src=\"%@\" alt=\"%@\"%@>", NppEscape(NppSafeURL(url)), NppEscape(NppPlainText(inner)), NppTitleAttribute(title)];
					} else {
						[out appendFormat:@"<a href=\"%@\"%@>%@</a>", NppEscape(NppSafeURL(url)), NppTitleAttribute(title), inner];
					}
					index = end;
					continue;
				}
			}
			[out appendString:image ? @"![" : @"["];
			index += image ? 2 : 1;
			continue;
		}

		if (c == '<') {
			NSTextCheckingResult *autolink = [NppRx(@"\\A<([A-Za-z][A-Za-z0-9+.-]{1,31}:[^\\s<>]*)>") firstMatchInString:text options:NSMatchingAnchored range:rest];
			if (autolink) {
				NSString *url = NppGroup(autolink, text, 1);
				[out appendFormat:@"<a href=\"%@\">%@</a>", NppEscape(NppSafeURL(url)), NppEscape(url)];
				index = NSMaxRange(autolink.range);
				continue;
			}
			NSTextCheckingResult *email = [NppRx(@"\\A<([A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*)>") firstMatchInString:text options:NSMatchingAnchored range:rest];
			if (email) {
				NSString *address = NppGroup(email, text, 1);
				[out appendFormat:@"<a href=\"mailto:%@\">%@</a>", NppEscape(address), NppEscape(address)];
				index = NSMaxRange(email.range);
				continue;
			}
			NSTextCheckingResult *tag = [NppRx(@"\\A(?:<!--[\\s\\S]*?-->|</?([A-Za-z][A-Za-z0-9-]*)(?:\\s+[A-Za-z_:][\\w:.-]*(?:\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s\"'=<>`]+))?)*\\s*/?>)") firstMatchInString:text options:NSMatchingAnchored range:rest];
			if (tag) {
				NSString *name = NppGroup(tag, text, 1).lowercaseString;
				BOOL blocked = [@[@"script", @"style", @"iframe", @"object", @"embed", @"textarea", @"title", @"xmp", @"noembed", @"noframes", @"plaintext", @"meta", @"link", @"base", @"form"] containsObject:name];
				NSString *raw = [text substringWithRange:tag.range];
				[out appendString:blocked ? NppEscape(raw) : raw];
				index = NSMaxRange(tag.range);
				continue;
			}
			[out appendString:@"&lt;"];
			index++;
			continue;
		}

		if (c == '&') {
			NSTextCheckingResult *entity = [NppRx(@"\\A&(?:#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z][A-Za-z0-9]{1,31});") firstMatchInString:text options:NSMatchingAnchored range:rest];
			if (entity) {
				[out appendString:[text substringWithRange:entity.range]];
				index = NSMaxRange(entity.range);
				continue;
			}
			[out appendString:@"&amp;"];
			index++;
			continue;
		}

		if (c == '*' || c == '_' || c == '~') {
			NSUInteger run = 0;
			while (index + run < length && [text characterAtIndex:index + run] == c) {
				run++;
			}
			BOOL opens = index + run < length && !NppIsSpace([text characterAtIndex:index + run]);
			if (c == '_' && index > 0 && NppIsWord([text characterAtIndex:index - 1])) {
				opens = NO;
			}
			if (opens && c == '~' && run == 2) {
				NSRange closing = [text rangeOfString:@"~~" options:0 range:NSMakeRange(index + 2, length - index - 2)];
				if (closing.location != NSNotFound && closing.location > index + 2 && !NppIsSpace([text characterAtIndex:closing.location - 1])) {
					NSString *inner = [text substringWithRange:NSMakeRange(index + 2, closing.location - index - 2)];
					[out appendFormat:@"<del>%@</del>", NppInline(inner, context)];
					index = NSMaxRange(closing);
					continue;
				}
			}
			if (opens && c != '~') {
				if (run >= 2) {
					NSUInteger closer = NppFindCloser(text, index + 2, c, 2);
					if (closer != NppNoMatch) {
						NSString *inner = [text substringWithRange:NSMakeRange(index + 2, closer - index - 2)];
						[out appendFormat:@"<strong>%@</strong>", NppInline(inner, context)];
						index = closer + 2;
						continue;
					}
				}
				NSUInteger closer = NppFindCloser(text, index + 1, c, 1);
				if (closer != NppNoMatch) {
					NSString *inner = [text substringWithRange:NSMakeRange(index + 1, closer - index - 1)];
					[out appendFormat:@"<em>%@</em>", NppInline(inner, context)];
					index = closer + 1;
					continue;
				}
			}
			[out appendString:[text substringWithRange:NSMakeRange(index, run)]];
			index += run;
			continue;
		}

		if ((c == 'h' || c == 'w') && (index == 0 || !(NppIsWord([text characterAtIndex:index - 1]) || [text characterAtIndex:index - 1] == '/'))) {
			NSTextCheckingResult *bare = [NppRx(@"\\A(?:https?://|www\\.)[^\\s<]+") firstMatchInString:text options:NSMatchingAnchored range:rest];
			if (bare) {
				NSString *url = [text substringWithRange:bare.range];
				while (url.length && [@".,:;!?*_~'\"" rangeOfString:[url substringFromIndex:url.length - 1]].location != NSNotFound) {
					url = [url substringToIndex:url.length - 1];
				}
				while ([url hasSuffix:@")"] && [url componentsSeparatedByString:@")"].count > [url componentsSeparatedByString:@"("].count) {
					url = [url substringToIndex:url.length - 1];
				}
				NSString *href = [url hasPrefix:@"www."] ? [@"http://" stringByAppendingString:url] : url;
				[out appendFormat:@"<a href=\"%@\">%@</a>", NppEscape(NppSafeURL(href)), NppEscape(url)];
				index += url.length;
				continue;
			}
		}

		if (c == '>') {
			[out appendString:@"&gt;"];
		} else if (c == '"') {
			[out appendString:@"&quot;"];
		} else {
			[out appendFormat:@"%C", c];
		}
		index++;
	}
	return out;
}

#pragma mark - Blocks

static NSString *const kNppBulletPattern = @"^( {0,3})([-+*])(?:([ \\t]+)(.*)|$)";
static NSString *const kNppOrderedPattern = @"^( {0,3})([0-9]{1,9})([.)])(?:([ \\t]+)(.*)|$)";
static NSString *const kNppFencePattern = @"^( {0,3})(`{3,}|~{3,})[ \\t]*([^`]*?)[ \\t]*$";
static NSString *const kNppHeadingPattern = @"^ {0,3}(#{1,6})(?:[ \\t]+(.*?))?(?:[ \\t]+#+)?[ \\t]*$";
static NSString *const kNppRulePattern = @"^ {0,3}(?:(?:\\*[ \\t]*){3,}|(?:-[ \\t]*){3,}|(?:_[ \\t]*){3,})$";
static NSString *const kNppQuotePattern = @"^ {0,3}> ?(.*)$";
static NSString *const kNppHTMLBlockPattern = @"^ {0,3}(?:<!--|<\\?|<![A-Za-z]|</?(?:address|article|aside|base|blockquote|body|caption|center|col|colgroup|dd|details|dialog|dir|div|dl|dt|fieldset|figcaption|figure|footer|form|h[1-6]|head|header|hr|html|iframe|legend|li|link|main|menu|nav|ol|optgroup|option|p|picture|pre|section|source|summary|table|tbody|td|tfoot|th|thead|tr|ul|video|audio)(?:[\\s/>]|$))";
// A line holding only a complete tag: an HTML block, but one that cannot interrupt a paragraph.
static NSString *const kNppHTMLTagLinePattern = @"^ {0,3}</?[A-Za-z][A-Za-z0-9-]*(?:\\s[^<>]*)?/?>[ \\t]*$";
static NSString *const kNppDefinitionPattern = @"^ {0,3}\\[([^\\]]+)\\]:[ \\t]*<?([^\\s>]+)>?(?:[ \\t]+(?:\"([^\"]*)\"|'([^']*)'|\\(([^)]*)\\)))?[ \\t]*$";
static NSString *const kNppDelimiterRowPattern = @"^ {0,3}\\|?[ \\t]*:?-+:?[ \\t]*(?:\\|[ \\t]*:?-+:?[ \\t]*)*\\|?[ \\t]*$";

static NSArray<NSString *> *NppSplitRow(NSString *line) {
	NSString *row = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	row = [row stringByReplacingOccurrencesOfString:@"\\|" withString:@"\uE000"];
	if ([row hasPrefix:@"|"]) {
		row = [row substringFromIndex:1];
	}
	if ([row hasSuffix:@"|"]) {
		row = [row substringToIndex:row.length - 1];
	}
	NSMutableArray<NSString *> *cells = [NSMutableArray array];
	for (NSString *cell in [row componentsSeparatedByString:@"|"]) {
		NSString *trimmed = [cell stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		[cells addObject:[trimmed stringByReplacingOccurrencesOfString:@"\uE000" withString:@"|"]];
	}
	return cells;
}

static BOOL NppStartsTable(NSArray<NSString *> *lines, NSUInteger index, NSUInteger end) {
	if (index + 1 >= end || [lines[index] rangeOfString:@"|"].location == NSNotFound || NppIndent(lines[index]) >= 4) {
		return NO;
	}
	NSString *delimiter = lines[index + 1];
	if ([delimiter rangeOfString:@"-"].location == NSNotFound || !NppMatch(kNppDelimiterRowPattern, delimiter)) {
		return NO;
	}
	if ([delimiter rangeOfString:@"|"].location == NSNotFound) {
		return NO;
	}
	return NppSplitRow(lines[index]).count == NppSplitRow(delimiter).count;
}

// Whether `line` begins a block that ends a paragraph above it.
static BOOL NppInterruptsParagraph(NSString *line) {
	if (NppMatch(kNppHeadingPattern, line) || NppMatch(kNppFencePattern, line) || NppMatch(kNppRulePattern, line) || NppMatch(kNppQuotePattern, line) || NppMatch(kNppHTMLBlockPattern, line)) {
		return YES;
	}
	NSTextCheckingResult *bullet = NppMatch(kNppBulletPattern, line);
	if (bullet && !NppIsBlank(NppGroup(bullet, line, 4))) {
		return YES;
	}
	NSTextCheckingResult *ordered = NppMatch(kNppOrderedPattern, line);
	return ordered && [NppGroup(ordered, line, 2) isEqualToString:@"1"] && !NppIsBlank(NppGroup(ordered, line, 5));
}

static NSString *NppLineAttribute(NSArray<NSNumber *> *numbers, NSUInteger index) {
	return index < numbers.count ? [NSString stringWithFormat:@" data-line=\"%ld\"", (long)numbers[index].integerValue] : @"";
}

static void NppRenderBlocks(NSArray<NSString *> *lines, NSArray<NSNumber *> *numbers, NppMarkdownContext *context, BOOL tight, NSMutableString *out);

static void NppRenderList(NSArray<NSString *> *lines, NSArray<NSNumber *> *numbers, NSUInteger *indexRef, NppMarkdownContext *context, NSMutableString *out) {
	NSUInteger index = *indexRef;
	NSUInteger end = lines.count;
	NSTextCheckingResult *first = NppMatch(kNppOrderedPattern, lines[index]);
	BOOL ordered = first != nil;
	NSString *delimiter = ordered ? NppGroup(first, lines[index], 3) : NppGroup(NppMatch(kNppBulletPattern, lines[index]), lines[index], 2);
	NSInteger start = ordered ? NppGroup(first, lines[index], 2).integerValue : 1;
	NSUInteger listLine = index;

	NSMutableArray<NSArray *> *items = [NSMutableArray array];
	BOOL loose = NO;
	while (index < end) {
		NSString *line = lines[index];
		NSTextCheckingResult *marker = ordered ? NppMatch(kNppOrderedPattern, line) : NppMatch(kNppBulletPattern, line);
		if (!marker || NppMatch(kNppRulePattern, line)) {
			break;
		}
		NSString *thisDelimiter = NppGroup(marker, line, ordered ? 3 : 2);
		if (![thisDelimiter isEqualToString:delimiter]) {
			break;
		}
		NSUInteger contentGroup = ordered ? 5 : 4;
		NSUInteger spaceGroup = ordered ? 4 : 3;
		NSUInteger markerEnd = NSMaxRange([marker rangeAtIndex:ordered ? 3 : 2]);
		NSString *spacing = NppGroup(marker, line, spaceGroup);
		NSString *content = NppGroup(marker, line, contentGroup);
		NSUInteger contentOffset = markerEnd + (spacing.length == 0 || spacing.length > 4 ? 1 : spacing.length);
		if (spacing.length > 4) {
			content = [[@"" stringByPaddingToLength:spacing.length - 1 withString:@" " startingAtIndex:0] stringByAppendingString:content];
		}
		NSMutableArray<NSString *> *itemLines = [NSMutableArray arrayWithObject:content];
		NSMutableArray<NSNumber *> *itemNumbers = [NSMutableArray arrayWithObject:numbers[index]];
		index++;
		BOOL inFence = NppMatch(kNppFencePattern, content) != nil;
		while (index < end) {
			NSString *next = lines[index];
			if (NppIsBlank(next)) {
				[itemLines addObject:@""];
				[itemNumbers addObject:numbers[index]];
				index++;
				continue;
			}
			if (NppIndent(next) >= contentOffset) {
				NSString *stripped = [next substringFromIndex:contentOffset];
				if (NppMatch(kNppFencePattern, stripped)) {
					inFence = !inFence;
				}
				[itemLines addObject:stripped];
				[itemNumbers addObject:numbers[index]];
				index++;
				continue;
			}
			BOOL previousBlank = NppIsBlank(itemLines.lastObject);
			if (!previousBlank && !inFence && !NppInterruptsParagraph(next) && !NppMatch(kNppBulletPattern, next) && !NppMatch(kNppOrderedPattern, next)) {
				[itemLines addObject:[next stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
				[itemNumbers addObject:numbers[index]];
				index++;
				continue;
			}
			break;
		}
		NSUInteger trailing = 0;
		while (itemLines.count > 1 && NppIsBlank(itemLines.lastObject)) {
			[itemLines removeLastObject];
			[itemNumbers removeLastObject];
			trailing++;
		}
		for (NSUInteger inner = 1; inner < itemLines.count; inner++) {
			if (NppIsBlank(itemLines[inner]) && inner + 1 < itemLines.count && NppIndent(itemLines[inner + 1]) == 0 && !NppMatch(kNppBulletPattern, itemLines[inner + 1]) && !NppMatch(kNppOrderedPattern, itemLines[inner + 1])) {
				loose = YES;
			}
		}
		[items addObject:@[itemLines, itemNumbers]];
		if (trailing > 0 && index < end) {
			NSTextCheckingResult *again = ordered ? NppMatch(kNppOrderedPattern, lines[index]) : NppMatch(kNppBulletPattern, lines[index]);
			if (again && [NppGroup(again, lines[index], ordered ? 3 : 2) isEqualToString:delimiter]) {
				loose = YES;
			} else {
				index -= trailing;
				break;
			}
		}
	}

	BOOL taskList = NO;
	NSMutableString *body = [NSMutableString string];
	for (NSArray *item in items) {
		NSMutableArray<NSString *> *itemLines = [item[0] mutableCopy];
		NSArray<NSNumber *> *itemNumbers = item[1];
		NSString *checkbox = @"";
		NSTextCheckingResult *task = NppMatch(@"^\\[([ xX])\\][ \\t]+(.*)$", itemLines[0]);
		if (task) {
			BOOL checked = ![NppGroup(task, itemLines[0], 1) isEqualToString:@" "];
			checkbox = checked ? @"<input type=\"checkbox\" disabled checked> " : @"<input type=\"checkbox\" disabled> ";
			itemLines[0] = NppGroup(task, itemLines[0], 2);
			taskList = YES;
		}
		NSMutableString *inner = [NSMutableString string];
		NppRenderBlocks(itemLines, itemNumbers, context, !loose, inner);
		while ([inner hasSuffix:@"\n"]) {
			[inner deleteCharactersInRange:NSMakeRange(inner.length - 1, 1)];
		}
		NSString *cls = task ? @" class=\"task-list-item\"" : @"";
		[body appendFormat:@"<li%@%@>%@%@</li>\n", cls, NppLineAttribute(itemNumbers, 0), checkbox, inner];
	}
	NSString *tag = ordered ? @"ol" : @"ul";
	NSString *startAttribute = ordered && start != 1 ? [NSString stringWithFormat:@" start=\"%ld\"", (long)start] : @"";
	NSString *cls = taskList ? @" class=\"contains-task-list\"" : @"";
	[out appendFormat:@"<%@%@%@%@>\n%@</%@>\n", tag, startAttribute, cls, NppLineAttribute(numbers, listLine), body, tag];
	*indexRef = index;
}

static void NppRenderBlocks(NSArray<NSString *> *lines, NSArray<NSNumber *> *numbers, NppMarkdownContext *context, BOOL tight, NSMutableString *out) {
	NSUInteger end = lines.count;
	NSUInteger index = 0;
	while (index < end) {
		NSString *line = lines[index];
		if (NppIsBlank(line)) {
			index++;
			continue;
		}
		NSUInteger indent = NppIndent(line);
		NSString *dataLine = NppLineAttribute(numbers, index);

		NSTextCheckingResult *fence = NppMatch(kNppFencePattern, line);
		if (fence) {
			NSString *marker = NppGroup(fence, line, 2);
			NSString *info = NppGroup(fence, line, 3);
			if ([marker hasPrefix:@"`"] && [info rangeOfString:@"`"].location != NSNotFound) {
				fence = nil;
			} else {
				NSUInteger fenceIndent = NppGroup(fence, line, 1).length;
				NSMutableString *code = [NSMutableString string];
				index++;
				while (index < end) {
					NSString *body = lines[index];
					NSString *closing = [body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
					if (NppIndent(body) < 4 && [closing hasPrefix:[marker substringToIndex:1]] && closing.length >= marker.length && [[closing stringByReplacingOccurrencesOfString:[marker substringToIndex:1] withString:@""] length] == 0) {
						index++;
						break;
					}
					[code appendString:NppStripIndent(body, fenceIndent)];
					[code appendString:@"\n"];
					index++;
				}
				NSString *language = [[info componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] firstObject] ?: @"";
				NSString *cls = language.length ? [NSString stringWithFormat:@" class=\"language-%@\"", NppEscape(NppUnescape(language))] : @"";
				NSString *highlighted = (language.length && gNppCodeHighlighter) ? gNppCodeHighlighter(code, NppUnescape(language)) : nil;
				[out appendFormat:@"<pre%@><code%@>%@</code></pre>\n", dataLine, cls, highlighted ?: NppEscape(code)];
				continue;
			}
		}

		if (indent >= 4) {
			NSMutableArray<NSString *> *code = [NSMutableArray array];
			while (index < end && (NppIsBlank(lines[index]) || NppIndent(lines[index]) >= 4)) {
				[code addObject:NppIsBlank(lines[index]) ? @"" : [lines[index] substringFromIndex:4]];
				index++;
			}
			while (code.count && [code.lastObject length] == 0) {
				[code removeLastObject];
			}
			[out appendFormat:@"<pre%@><code>%@\n</code></pre>\n", dataLine, NppEscape([code componentsJoinedByString:@"\n"])];
			continue;
		}

		NSTextCheckingResult *heading = NppMatch(kNppHeadingPattern, line);
		if (heading) {
			NSUInteger level = NppGroup(heading, line, 1).length;
			NSString *inner = NppInline(NppGroup(heading, line, 2), context);
			[out appendFormat:@"<h%lu id=\"%@\"%@>%@</h%lu>\n", (unsigned long)level, NppEscape(NppHeadingSlug(inner, context)), dataLine, inner, (unsigned long)level];
			index++;
			continue;
		}

		if (NppMatch(kNppRulePattern, line)) {
			[out appendFormat:@"<hr%@>\n", dataLine];
			index++;
			continue;
		}

		if (NppMatch(kNppQuotePattern, line)) {
			NSMutableArray<NSString *> *quoted = [NSMutableArray array];
			NSMutableArray<NSNumber *> *quotedNumbers = [NSMutableArray array];
			while (index < end) {
				NSTextCheckingResult *quote = NppMatch(kNppQuotePattern, lines[index]);
				if (quote) {
					[quoted addObject:NppExpandTabs(NppGroup(quote, lines[index], 1))];
				} else if (!NppIsBlank(lines[index]) && quoted.count && !NppIsBlank(quoted.lastObject) && !NppInterruptsParagraph(lines[index])) {
					[quoted addObject:lines[index]];
				} else {
					break;
				}
				[quotedNumbers addObject:numbers[index]];
				index++;
			}
			NSString *alert = nil;
			NSTextCheckingResult *alertMatch = quoted.count ? NppMatch(@"^\\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\\][ \\t]*$", quoted[0]) : nil;
			if (alertMatch) {
				alert = NppGroup(alertMatch, quoted[0], 1).lowercaseString;
				[quoted removeObjectAtIndex:0];
				[quotedNumbers removeObjectAtIndex:0];
			}
			NSMutableString *inner = [NSMutableString string];
			NppRenderBlocks(quoted, quotedNumbers, context, NO, inner);
			if (alert) {
				NSString *title = [[alert substringToIndex:1].uppercaseString stringByAppendingString:[alert substringFromIndex:1]];
				[out appendFormat:@"<div class=\"markdown-alert markdown-alert-%@\"%@>\n<p class=\"markdown-alert-title\">%@</p>\n%@</div>\n", alert, dataLine, title, inner];
			} else {
				[out appendFormat:@"<blockquote%@>\n%@</blockquote>\n", dataLine, inner];
			}
			continue;
		}

		if (NppMatch(kNppBulletPattern, line) || NppMatch(kNppOrderedPattern, line)) {
			NppRenderList(lines, numbers, &index, context, out);
			continue;
		}

		if (NppMatch(kNppHTMLBlockPattern, line) || NppMatch(kNppHTMLTagLinePattern, line)) {
			NSMutableArray<NSString *> *html = [NSMutableArray array];
			while (index < end && !NppIsBlank(lines[index])) {
				[html addObject:lines[index]];
				index++;
			}
			NSString *raw = [html componentsJoinedByString:@"\n"];
			raw = [NppRx(@"(?i)<(/?)(script|style|iframe|object|embed|textarea|title|xmp|noembed|noframes|plaintext|meta|link|base|form)\\b") stringByReplacingMatchesInString:raw options:0 range:NSMakeRange(0, raw.length) withTemplate:@"&lt;$1$2"];
			[out appendFormat:@"%@\n", raw];
			continue;
		}

		if (NppStartsTable(lines, index, end)) {
			NSArray<NSString *> *header = NppSplitRow(line);
			NSArray<NSString *> *delimiters = NppSplitRow(lines[index + 1]);
			NSMutableArray<NSString *> *aligns = [NSMutableArray array];
			for (NSString *cell in delimiters) {
				BOOL left = [cell hasPrefix:@":"];
				BOOL right = [cell hasSuffix:@":"];
				[aligns addObject:left && right ? @" style=\"text-align:center\"" : right ? @" style=\"text-align:right\"" : left ? @" style=\"text-align:left\"" : @""];
			}
			NSMutableString *table = [NSMutableString stringWithFormat:@"<table%@>\n<thead>\n<tr>", dataLine];
			for (NSUInteger column = 0; column < header.count; column++) {
				[table appendFormat:@"<th%@>%@</th>", aligns[column], NppInline(header[column], context)];
			}
			[table appendString:@"</tr>\n</thead>\n"];
			index += 2;
			BOOL hasBody = NO;
			while (index < end && !NppIsBlank(lines[index]) && !NppInterruptsParagraph(lines[index])) {
				if (!hasBody) {
					[table appendString:@"<tbody>\n"];
					hasBody = YES;
				}
				NSArray<NSString *> *cells = NppSplitRow(lines[index]);
				[table appendFormat:@"<tr%@>", NppLineAttribute(numbers, index)];
				for (NSUInteger column = 0; column < header.count; column++) {
					NSString *cell = column < cells.count ? cells[column] : @"";
					[table appendFormat:@"<td%@>%@</td>", aligns[column], NppInline(cell, context)];
				}
				[table appendString:@"</tr>\n"];
				index++;
			}
			if (hasBody) {
				[table appendString:@"</tbody>\n"];
			}
			[table appendString:@"</table>\n"];
			[out appendString:table];
			continue;
		}

		if (NppMatch(kNppDefinitionPattern, line)) {
			index++;
			continue;
		}

		// Paragraph, possibly turned into a setext heading by the line below it.
		NSMutableArray<NSString *> *paragraph = [NSMutableArray array];
		NSUInteger setext = 0;
		while (index < end) {
			NSString *current = lines[index];
			if (NppIsBlank(current)) {
				break;
			}
			if (paragraph.count) {
				if (NppMatch(@"^ {0,3}=+[ \\t]*$", current)) {
					setext = 1;
					index++;
					break;
				}
				if (NppMatch(@"^ {0,3}-+[ \\t]*$", current)) {
					setext = 2;
					index++;
					break;
				}
				if (NppInterruptsParagraph(current) || NppStartsTable(lines, index, end)) {
					break;
				}
			}
			[paragraph addObject:[current stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length ? [current substringFromIndex:NppIndent(current)] : current];
			index++;
		}
		NSString *joined = [paragraph componentsJoinedByString:@"\n"];
		NSString *trailingTrimmed = [joined stringByReplacingOccurrencesOfString:@"[ \\t]+$" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, joined.length)];
		NSString *inner = NppInline(trailingTrimmed, context);
		if (setext) {
			[out appendFormat:@"<h%lu id=\"%@\"%@>%@</h%lu>\n", (unsigned long)setext, NppEscape(NppHeadingSlug(inner, context)), dataLine, inner, (unsigned long)setext];
		} else if (tight) {
			[out appendFormat:@"%@\n", inner];
		} else {
			[out appendFormat:@"<p%@>%@</p>\n", dataLine, inner];
		}
	}
}

static void NppCollectDefinitions(NSArray<NSString *> *lines, NppMarkdownContext *context) {
	BOOL inFence = NO;
	for (NSString *line in lines) {
		if (NppMatch(kNppFencePattern, line)) {
			inFence = !inFence;
			continue;
		}
		if (inFence) {
			continue;
		}
		NSString *stripped = line;
		while (NppMatch(kNppQuotePattern, stripped)) {
			stripped = NppGroup(NppMatch(kNppQuotePattern, stripped), stripped, 1);
		}
		NSTextCheckingResult *definition = NppMatch(kNppDefinitionPattern, [stripped stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]);
		if (!definition) {
			continue;
		}
		NSString *trimmed = [stripped stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		NSString *key = NppReferenceKey(NppGroup(definition, trimmed, 1));
		if (key.length == 0 || context.references[key]) {
			continue;
		}
		NSString *title = @"";
		for (NSUInteger group = 3; group <= 5; group++) {
			if ([definition rangeAtIndex:group].location != NSNotFound) {
				title = NppGroup(definition, trimmed, group);
			}
		}
		context.references[key] = @[NppUnescape(NppGroup(definition, trimmed, 2)), title];
	}
}

NSString *NppMarkdownHTML(NSString *markdown) {
	NSString *normalized = [[markdown ?: @"" stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
	NSArray<NSString *> *raw = [normalized componentsSeparatedByString:@"\n"];
	NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:raw.count];
	NSMutableArray<NSNumber *> *numbers = [NSMutableArray arrayWithCapacity:raw.count];
	for (NSUInteger index = 0; index < raw.count; index++) {
		[lines addObject:NppExpandTabs(raw[index])];
		[numbers addObject:@(index)];
	}
	NSMutableString *out = [NSMutableString string];
	// YAML front matter: shown as a quiet code block rather than as a rule and a heading.
	if (lines.count > 2 && [lines[0] isEqualToString:@"---"]) {
		for (NSUInteger index = 1; index < lines.count; index++) {
			if ([lines[index] isEqualToString:@"---"] || [lines[index] isEqualToString:@"..."]) {
				NSString *yaml = [[lines subarrayWithRange:NSMakeRange(1, index - 1)] componentsJoinedByString:@"\n"];
				[out appendFormat:@"<pre class=\"front-matter\" data-line=\"0\"><code>%@</code></pre>\n", NppEscape(yaml)];
				[lines removeObjectsInRange:NSMakeRange(0, index + 1)];
				[numbers removeObjectsInRange:NSMakeRange(0, index + 1)];
				break;
			}
		}
	}
	NppMarkdownContext *context = [NppMarkdownContext new];
	NppCollectDefinitions(lines, context);
	NppRenderBlocks(lines, numbers, context, NO, out);
	return out;
}

#pragma mark - Kinds

BOOL NppPreviewIsMarkdown(NSString *language, NSString *lexer) {
	NSString *lang = language.lowercaseString ?: @"";
	return [lang containsString:@"markdown"] || [lang isEqualToString:@"md"] || [lexer.lowercaseString isEqualToString:@"markdown"];
}

NppPreviewKind NppPreviewKindFor(NSString *language, NSString *lexer, NSString *path) {
	NSString *lang = language.lowercaseString ?: @"";
	NSString *extension = path.pathExtension.lowercaseString ?: @"";
	if (NppPreviewIsMarkdown(language, lexer) || [@[@"md", @"markdown", @"mdown", @"mkd", @"mkdn", @"mdwn", @"mdx"] containsObject:extension]) {
		return NppPreviewKindMarkdown;
	}
	if ([extension isEqualToString:@"svg"]) {
		return NppPreviewKindSVG;
	}
	if ([extension isEqualToString:@"csv"]) {
		return NppPreviewKindCSV;
	}
	if ([extension isEqualToString:@"tsv"] || [extension isEqualToString:@"tab"]) {
		return NppPreviewKindTSV;
	}
	if ([@[@"json", @"geojson", @"webmanifest"] containsObject:extension] || ([lang isEqualToString:@"json"] && extension.length == 0)) {
		return NppPreviewKindJSON;
	}
	if ([@[@"html", @"htm", @"xhtml", @"shtml"] containsObject:extension] || ([lang isEqualToString:@"html"] && ![extension isEqualToString:@"php"])) {
		return NppPreviewKindHTML;
	}
	if ([@[@"yaml", @"yml"] containsObject:extension] || ([lang isEqualToString:@"yaml"] && extension.length == 0)) {
		return NppPreviewKindYAML;
	}
	if ([extension isEqualToString:@"toml"] || ([lang isEqualToString:@"toml"] && extension.length == 0)) {
		return NppPreviewKindTOML;
	}
	if ([@[@"xml", @"plist", @"xsd", @"xsl", @"xslt", @"rss", @"atom", @"xaml", @"csproj", @"vcxproj", @"props", @"targets", @"storyboard", @"xib", @"gpx", @"kml", @"pom", @"resx", @"config", @"nuspec", @"wsdl", @"xlf", @"xliff"] containsObject:extension] || ([lang isEqualToString:@"xml"] && extension.length == 0)) {
		return NppPreviewKindXML;
	}
	return NppPreviewKindNone;
}

NSString *NppPreviewKindName(NppPreviewKind kind) {
	switch (kind) {
	case NppPreviewKindMarkdown: return @"markdown";
	case NppPreviewKindHTML: return @"html";
	case NppPreviewKindSVG: return @"svg";
	case NppPreviewKindCSV: return @"csv";
	case NppPreviewKindTSV: return @"tsv";
	case NppPreviewKindJSON: return @"json";
	case NppPreviewKindYAML: return @"yaml";
	case NppPreviewKindTOML: return @"toml";
	case NppPreviewKindXML: return @"xml";
	default: return @"";
	}
}

#pragma mark - CSV and TSV

static const NSUInteger kNppTableRowLimit = 5000;

static unichar NppDetectSeparator(NSString *text) {
	NSUInteger counts[3] = {0, 0, 0};
	BOOL quoted = NO;
	for (NSUInteger index = 0; index < text.length; index++) {
		unichar c = [text characterAtIndex:index];
		if (c == '"') {
			quoted = !quoted;
		} else if (!quoted && (c == '\n' || c == '\r')) {
			break;
		} else if (!quoted) {
			if (c == ',') counts[0]++;
			else if (c == ';') counts[1]++;
			else if (c == '\t') counts[2]++;
		}
	}
	if (counts[1] > counts[0] && counts[1] >= counts[2]) {
		return ';';
	}
	if (counts[2] > counts[0] && counts[2] > counts[1]) {
		return '\t';
	}
	return ',';
}

static BOOL NppLooksNumeric(NSString *cell) {
	return cell.length > 0 && cell.length < 40 && NppMatch(@"^[-+]?(?:[0-9]{1,3}(?:[,.' ][0-9]{3})*|[0-9]+)(?:[.,][0-9]+)?(?:[eE][-+]?[0-9]+)?%?$", cell) != nil;
}

// The value of a numeric cell: "3,153,000", "1.091.000", "111,7", "12.5%".
static BOOL NppNumberValue(NSString *cell, BOOL decimalComma, double *value) {
	NSString *trimmed = [cell stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	if (!NppLooksNumeric(trimmed)) {
		return NO;
	}
	NSString *s = [trimmed stringByReplacingOccurrencesOfString:@"%" withString:@""];
	s = [[s stringByReplacingOccurrencesOfString:@"'" withString:@""] stringByReplacingOccurrencesOfString:@" " withString:@""];
	NSRange comma = [s rangeOfString:@"," options:NSBackwardsSearch];
	NSRange dot = [s rangeOfString:@"." options:NSBackwardsSearch];
	if (comma.location != NSNotFound && dot.location != NSNotFound) {
		BOOL commaDecimal = comma.location > dot.location;
		s = [s stringByReplacingOccurrencesOfString:commaDecimal ? @"." : @"," withString:@""];
		s = [s stringByReplacingOccurrencesOfString:@"," withString:@"."];
	} else if (comma.location != NSNotFound || dot.location != NSNotFound) {
		NSString *mark = comma.location != NSNotFound ? @"," : @".";
		NSUInteger marks = [s componentsSeparatedByString:mark].count - 1;
		BOOL groups = NppMatch([NSString stringWithFormat:@"^[-+]?[0-9]{1,3}(?:\\%@[0-9]{3})+(?:[eE][-+]?[0-9]+)?$", mark], s) != nil;
		BOOL thousands = groups && (marks > 1 || ([mark isEqualToString:@","] ? !decimalComma : decimalComma));
		s = thousands ? [s stringByReplacingOccurrencesOfString:mark withString:@""] : [s stringByReplacingOccurrencesOfString:@"," withString:@"."];
	}
	*value = s.doubleValue;
	return YES;
}

static NSString *NppFormatNumber(double value) {
	static NSNumberFormatter *formatter;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		formatter = [NSNumberFormatter new];
		formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
		formatter.numberStyle = NSNumberFormatterDecimalStyle;
		formatter.maximumFractionDigits = 2;
	});
	return [formatter stringFromNumber:@(value)] ?: @"";
}

NSString *NppDelimitedHTML(NSString *text, BOOL tabSeparated) {
	NSString *source = text ?: @"";
	unichar separator = tabSeparated ? '\t' : NppDetectSeparator(source);
	NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
	NSMutableArray<NSNumber *> *rowLines = [NSMutableArray array];
	NSMutableArray<NSString *> *row = [NSMutableArray array];
	NSMutableString *field = [NSMutableString string];
	BOOL quoted = NO;
	BOOL truncated = NO;
	NSUInteger line = 0;
	NSUInteger rowLine = 0;
	NSUInteger length = source.length;
	for (NSUInteger index = 0; index <= length; index++) {
		unichar c = index < length ? [source characterAtIndex:index] : '\n';
		if (quoted && index < length) {
			if (c == '"') {
				if (index + 1 < length && [source characterAtIndex:index + 1] == '"') {
					[field appendString:@"\""];
					index++;
				} else {
					quoted = NO;
				}
			} else {
				if (c == '\n') {
					line++;
				}
				[field appendFormat:@"%C", c];
			}
			continue;
		}
		if (c == '"' && field.length == 0 && !tabSeparated) {
			quoted = YES;
		} else if (c == separator) {
			[row addObject:[field copy]];
			[field setString:@""];
		} else if (c == '\n' || c == '\r') {
			if (c == '\r' && index + 1 < length && [source characterAtIndex:index + 1] == '\n') {
				index++;
			}
			BOOL emptyLine = row.count == 0 && field.length == 0;
			if (!emptyLine || index < length) {
				if (!emptyLine) {
					[row addObject:[field copy]];
					[rows addObject:[row copy]];
					[rowLines addObject:@(rowLine)];
				}
			}
			[row removeAllObjects];
			[field setString:@""];
			line++;
			rowLine = line;
			if (rows.count > kNppTableRowLimit) {
				truncated = YES;
				break;
			}
		} else {
			[field appendFormat:@"%C", c];
		}
	}
	if (rows.count == 0) {
		return @"<p class=\"note\">This file has no rows.</p>";
	}
	NSUInteger columns = 0;
	for (NSArray *cells in rows) {
		columns = MAX(columns, cells.count);
	}
	// A column is numeric when every filled cell in it is a number.
	BOOL decimalComma = separator == ';';
	NSUInteger shown = MIN(rows.count, kNppTableRowLimit + 1);
	NSMutableArray<NSNumber *> *numericColumns = [NSMutableArray array];
	for (NSUInteger column = 0; column < columns; column++) {
		NSUInteger filled = 0;
		BOOL numeric = YES;
		for (NSUInteger index = 1; index < shown && numeric; index++) {
			NSString *cell = column < rows[index].count ? rows[index][column] : @"";
			if ([cell stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length == 0) {
				continue;
			}
			double value = 0;
			numeric = NppNumberValue(cell, decimalComma, &value);
			filled++;
		}
		[numericColumns addObject:@(numeric && filled > 0)];
	}
	NSMutableString *html = [NSMutableString string];
	NSString *separatorName = separator == ';' ? @"semicolon" : separator == '\t' ? @"tab" : @"comma";
	if (rows.count > 2) {
		[html appendString:@"<p class=\"table-tools\"><input class=\"table-filter\" type=\"search\" placeholder=\"Filter rows\" aria-label=\"Filter rows\"> <span class=\"filter-count note\"></span></p>\n"];
	}
	[html appendFormat:@"<p class=\"note\">%lu %@ × %lu %@ · %@-separated%@</p>\n", (unsigned long)(rows.count - 1), rows.count == 2 ? @"row" : @"rows", (unsigned long)columns, columns == 1 ? @"column" : @"columns", separatorName, truncated ? [NSString stringWithFormat:@" · showing the first %lu rows", (unsigned long)kNppTableRowLimit] : @""];
	[html appendString:@"<table class=\"data-table\">\n<thead><tr><th class=\"rn\"></th>"];
	NSArray<NSString *> *header = rows[0];
	for (NSUInteger column = 0; column < columns; column++) {
		[html appendFormat:@"<th%@ title=\"Click to sort\">%@</th>", numericColumns[column].boolValue ? @" class=\"num\"" : @"", NppEscape(column < header.count ? header[column] : @"")];
	}
	[html appendFormat:@"</tr></thead>\n<tbody>\n"];
	double *sums = (double *)calloc(MAX((NSUInteger)1, columns), sizeof(double));
	NSUInteger *counts = (NSUInteger *)calloc(MAX((NSUInteger)1, columns), sizeof(NSUInteger));
	for (NSUInteger index = 1; index < rows.count && index <= kNppTableRowLimit; index++) {
		NSArray<NSString *> *cells = rows[index];
		[html appendFormat:@"<tr data-line=\"%lu\"><td class=\"rn\">%lu</td>", (unsigned long)rowLines[index].unsignedIntegerValue, (unsigned long)index];
		for (NSUInteger column = 0; column < columns; column++) {
			NSString *cell = column < cells.count ? cells[column] : @"";
			double value = 0;
			if (numericColumns[column].boolValue && NppNumberValue(cell, decimalComma, &value)) {
				sums[column] += value;
				counts[column]++;
				[html appendFormat:@"<td class=\"num\" data-n=\"%.17g\">%@</td>", value, NppEscape(cell)];
			} else {
				[html appendFormat:@"<td%@>%@</td>", NppLooksNumeric(cell) ? @" class=\"num\"" : @"", NppEscape(cell)];
			}
		}
		[html appendString:@"</tr>\n"];
	}
	[html appendString:@"</tbody>\n"];
	if ([numericColumns containsObject:@YES] && rows.count > 2) {
		[html appendString:@"<tfoot>"];
		for (NSString *label in @[@"Sum", @"Average"]) {
			BOOL average = [label isEqualToString:@"Average"];
			[html appendFormat:@"<tr class=\"stats\" data-stat=\"%@\"><td class=\"rn\">%@</td>", average ? @"avg" : @"sum", label];
			for (NSUInteger column = 0; column < columns; column++) {
				if (!numericColumns[column].boolValue || counts[column] == 0) {
					[html appendString:@"<td></td>"];
					continue;
				}
				double value = average ? sums[column] / counts[column] : sums[column];
				[html appendFormat:@"<td class=\"num\">%@</td>", NppFormatNumber(value)];
			}
			[html appendString:@"</tr>"];
		}
		[html appendString:@"</tfoot>\n"];
	}
	free(sums);
	free(counts);
	[html appendString:@"</table>\n"];
	return html;
}

#pragma mark - JSON

typedef struct {
	const unichar *text;
	NSUInteger length;
	NSUInteger index;
	NSUInteger nodes;
	NSString *error;
	NSUInteger line;
} NppJSONReader;

static const NSUInteger kNppJSONNodeLimit = 200000;

static void NppJSONSkip(NppJSONReader *reader) {
	while (reader->index < reader->length) {
		unichar c = reader->text[reader->index];
		if (c != ' ' && c != '\t' && c != '\n' && c != '\r') {
			break;
		}
		if (c == '\n') {
			reader->line++;
		}
		reader->index++;
	}
}

static void NppJSONFail(NppJSONReader *reader, NSString *message) {
	if (!reader->error) {
		reader->error = message;
	}
}

static NSString *NppJSONString(NppJSONReader *reader) {
	if (reader->index >= reader->length || reader->text[reader->index] != '"') {
		NppJSONFail(reader, @"Expected a string");
		return nil;
	}
	reader->index++;
	NSMutableString *value = [NSMutableString string];
	while (reader->index < reader->length) {
		unichar c = reader->text[reader->index++];
		if (c == '"') {
			return value;
		}
		if (c == '\n') {
			break;
		}
		if (c != '\\') {
			[value appendFormat:@"%C", c];
			continue;
		}
		if (reader->index >= reader->length) {
			break;
		}
		unichar escape = reader->text[reader->index++];
		switch (escape) {
		case '"': [value appendString:@"\""]; break;
		case '\\': [value appendString:@"\\"]; break;
		case '/': [value appendString:@"/"]; break;
		case 'b': [value appendString:@"\b"]; break;
		case 'f': [value appendString:@"\f"]; break;
		case 'n': [value appendString:@"\n"]; break;
		case 'r': [value appendString:@"\r"]; break;
		case 't': [value appendString:@"\t"]; break;
		case 'u': {
			if (reader->index + 4 > reader->length) {
				NppJSONFail(reader, @"Bad \\u escape");
				return nil;
			}
			NSString *hex = [NSString stringWithCharacters:reader->text + reader->index length:4];
			unsigned code = 0;
			if (![[NSScanner scannerWithString:hex] scanHexInt:&code]) {
				NppJSONFail(reader, @"Bad \\u escape");
				return nil;
			}
			unichar character = (unichar)code;
			[value appendString:[NSString stringWithCharacters:&character length:1]];
			reader->index += 4;
			break;
		}
		default:
			NppJSONFail(reader, @"Bad escape in string");
			return nil;
		}
	}
	NppJSONFail(reader, @"Unterminated string");
	return nil;
}

// The path of a child, as JavaScript would write it: settings.theme, items[0], ["a b"].
static NSString *NppJSONChildPath(NSString *parent, NSString *name, NSUInteger index, BOOL object) {
	if (!object) {
		return [NSString stringWithFormat:@"%@[%lu]", parent, (unsigned long)index];
	}
	if (NppMatch(@"^[A-Za-z_$][A-Za-z0-9_$]*$", name)) {
		return parent.length ? [NSString stringWithFormat:@"%@.%@", parent, name] : name;
	}
	NSData *quoted = [NSJSONSerialization dataWithJSONObject:@[name] options:0 error:nil];
	NSString *literal = quoted ? [[NSString alloc] initWithData:quoted encoding:NSUTF8StringEncoding] : @"[\"\"]";
	return [parent stringByAppendingString:literal];
}

// Where a value's trailing comma goes. The enclosing object or array replaces it
// with a comma or with nothing once it knows whether another value follows.
static NSString *const kNppJSONComma = @"<!--npp-comma-->";
static NSString *NppJSONTreeHTML(NSString *json);

static void NppJSONValue(NppJSONReader *reader, NSString *keyHTML, NSString *path, NSUInteger depth, NSMutableString *out) {
	if (reader->error) {
		return;
	}
	if (++reader->nodes > kNppJSONNodeLimit) {
		NppJSONFail(reader, @"too-large");
		return;
	}
	if (depth > 400) {
		NppJSONFail(reader, @"Nested too deeply");
		return;
	}
	NppJSONSkip(reader);
	if (reader->index >= reader->length) {
		NppJSONFail(reader, @"Unexpected end of JSON");
		return;
	}
	unichar c = reader->text[reader->index];
	NSString *lineAttribute = [NSString stringWithFormat:@" data-line=\"%lu\"", (unsigned long)reader->line];
	if (c == '{' || c == '[') {
		BOOL object = c == '{';
		unichar close = object ? '}' : ']';
		reader->index++;
		NSMutableString *children = [NSMutableString string];
		NSUInteger count = 0;
		NppJSONSkip(reader);
		if (reader->index < reader->length && reader->text[reader->index] == close) {
			reader->index++;
			[out appendFormat:@"<div class=\"leaf\"%@>%@<span class=\"jc\">%@</span>%@</div>\n", lineAttribute, keyHTML, object ? @"{}" : @"[]", kNppJSONComma];
			return;
		}
		while (!reader->error) {
			NSString *childKey;
			NSString *childPath;
			if (object) {
				NppJSONSkip(reader);
				NSString *name = NppJSONString(reader);
				if (!name) {
					NppJSONFail(reader, @"Expected a property name");
					return;
				}
				NppJSONSkip(reader);
				if (reader->index >= reader->length || reader->text[reader->index] != ':') {
					NppJSONFail(reader, @"Expected ':'");
					return;
				}
				reader->index++;
				childPath = NppJSONChildPath(path, name, count, YES);
				childKey = [NSString stringWithFormat:@"<span class=\"jk\" data-path=\"%@\" title=\"Double-click to copy the path\">\"%@\"</span>: ", NppEscape(childPath), NppEscape(name)];
			} else {
				childPath = NppJSONChildPath(path, nil, count, NO);
				childKey = [NSString stringWithFormat:@"<span class=\"ji\" data-path=\"%@\" title=\"Double-click to copy the path\">%lu</span>: ", NppEscape(childPath), (unsigned long)count];
			}
			NSUInteger childStart = children.length;
			NppJSONValue(reader, childKey, childPath, depth + 1, children);
			count++;
			NppJSONSkip(reader);
			if (reader->index >= reader->length) {
				NppJSONFail(reader, @"Unexpected end of JSON");
				return;
			}
			unichar next = reader->text[reader->index++];
			[children replaceOccurrencesOfString:kNppJSONComma withString:(next == ',' ? @"<span class=\"jp\">,</span>" : @"") options:0 range:NSMakeRange(childStart, children.length - childStart)];
			if (next == close) {
				break;
			}
			if (next != ',') {
				reader->index--;
				NppJSONFail(reader, object ? @"Expected ',' or '}'" : @"Expected ',' or ']'");
				return;
			}
		}
		NSString *summary = object ? [NSString stringWithFormat:@"{ %lu %@ }", (unsigned long)count, count == 1 ? @"key" : @"keys"] : [NSString stringWithFormat:@"[ %lu %@ ]", (unsigned long)count, count == 1 ? @"item" : @"items"];
		// Open: the opening bracket, the members, the closing bracket on its own line,
		// as in the file. Collapsed: a one-line summary.
		[out appendFormat:@"<details%@%@><summary>%@<span class=\"jo\">%@</span><span class=\"jc\">%@</span>%@</summary><div class=\"kids\">\n%@</div><div class=\"jclose\">%@%@</div></details>\n", depth < 2 ? @" open" : @"", lineAttribute, keyHTML, object ? @"{" : @"[", summary, kNppJSONComma, children, object ? @"}" : @"]", kNppJSONComma];
		return;
	}
	NSString *leaf = nil;
	NSString *cls = nil;
	if (c == '"') {
		NSString *value = NppJSONString(reader);
		if (!value) {
			return;
		}
		NSString *escaped = NppEscape(value);
		if ([value hasPrefix:@"http://"] || [value hasPrefix:@"https://"]) {
			leaf = [NSString stringWithFormat:@"\"<a href=\"%@\">%@</a>\"", NppEscape(NppSafeURL(value)), escaped];
		} else {
			leaf = [NSString stringWithFormat:@"\"%@\"", [escaped stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"]];
		}
		cls = @"js";
	} else if (c == '-' || (c >= '0' && c <= '9')) {
		NSUInteger start = reader->index;
		while (reader->index < reader->length && [@"+-0123456789.eE" rangeOfString:[NSString stringWithCharacters:reader->text + reader->index length:1]].location != NSNotFound) {
			reader->index++;
		}
		NSString *number = [NSString stringWithCharacters:reader->text + start length:reader->index - start];
		if (!NppMatch(@"^-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][-+]?[0-9]+)?$", number)) {
			reader->index = start;
			NppJSONFail(reader, @"Bad number");
			return;
		}
		leaf = number;
		cls = @"jn";
	} else {
		for (NSString *literal in @[@"true", @"false", @"null"]) {
			if (reader->index + literal.length <= reader->length && [[NSString stringWithCharacters:reader->text + reader->index length:literal.length] isEqualToString:literal]) {
				leaf = literal;
				cls = [literal isEqualToString:@"null"] ? @"jz" : @"jb";
				reader->index += literal.length;
				break;
			}
		}
		if (!leaf) {
			NppJSONFail(reader, @"Unexpected character");
			return;
		}
	}
	[out appendFormat:@"<div class=\"leaf\"%@>%@<span class=\"%@\">%@</span>%@</div>\n", lineAttribute, keyHTML, cls, leaf, kNppJSONComma];
}

NSString *NppJSONHTML(NSString *json) {
	return [NppJSONTreeHTML(json) stringByReplacingOccurrencesOfString:kNppJSONComma withString:@""];
}

static NSString *NppJSONTreeHTML(NSString *json) {
	NSString *source = json ?: @"";
	NSUInteger length = source.length;
	unichar *buffer = (unichar *)malloc(sizeof(unichar) * MAX((NSUInteger)1, length));
	[source getCharacters:buffer range:NSMakeRange(0, length)];
	NppJSONReader reader = {buffer, length, 0, 0, nil, 0};
	if (length && buffer[0] == 0xFEFF) {
		reader.index = 1;
	}
	NSMutableString *tree = [NSMutableString string];
	NppJSONSkip(&reader);
	if (reader.index >= length) {
		free(buffer);
		return @"<p class=\"note\">This file is empty.</p>";
	}
	NppJSONValue(&reader, @"", @"", 0, tree);
	NppJSONSkip(&reader);
	if (!reader.error && reader.index < length) {
		NppJSONFail(&reader, @"Unexpected text after the JSON value");
	}
	NSString *result;
	if ([reader.error isEqualToString:@"too-large"]) {
		result = [NSString stringWithFormat:@"<p class=\"note\">This JSON has more than %lu values, too many to show as a tree.</p>", (unsigned long)kNppJSONNodeLimit];
	} else if (reader.error) {
		NSUInteger line = 1;
		NSUInteger column = 1;
		for (NSUInteger index = 0; index < MIN(reader.index, length); index++) {
			if (buffer[index] == '\n') {
				line++;
				column = 1;
			} else {
				column++;
			}
		}
		result = [NSString stringWithFormat:@"<p class=\"preview-error\">%@ at line %lu, column %lu.</p>", NppEscape(reader.error), (unsigned long)line, (unsigned long)column];
	} else {
		result = [NSString stringWithFormat:@"<div class=\"json\">\n%@</div>\n", tree];
	}
	free(buffer);
	return result;
}

#pragma mark - SVG

static NSString *NppSVGHTML(NSString *text) {
	if ([text rangeOfString:@"<svg" options:NSCaseInsensitiveSearch].location == NSNotFound) {
		return @"<p class=\"preview-error\">No &lt;svg&gt; element found.</p>";
	}
	NSString *data = [[text dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
	return [NSString stringWithFormat:@"<div class=\"svg-wrap\"><img alt=\"SVG preview\" src=\"data:image/svg+xml;base64,%@\"></div>", data];
}

#pragma mark - Page

void NppSetCodeHighlighter(NppCodeHighlightBlock highlighter) {
	gNppCodeHighlighter = [highlighter copy];
}

NSString *NppPreviewBody(NSString *text, NppPreviewKind kind) {
	switch (kind) {
	case NppPreviewKindMarkdown: return NppMarkdownHTML(text ?: @"");
	case NppPreviewKindHTML: return text ?: @"";
	case NppPreviewKindSVG: return NppSVGHTML(text ?: @"");
	case NppPreviewKindCSV: return NppDelimitedHTML(text, NO);
	case NppPreviewKindTSV: return NppDelimitedHTML(text, YES);
	case NppPreviewKindJSON: return NppJSONHTML(text);
	case NppPreviewKindYAML: return NppYAMLHTML(text ?: @"");
	case NppPreviewKindTOML: return NppTOMLHTML(text ?: @"");
	case NppPreviewKindXML: return NppXMLHTML(text ?: @"");
	default: return [NSString stringWithFormat:@"<pre>%@</pre>", NppEscape(text ?: @"")];
	}
}

NSString *NppPreviewBodyHTML(NSString *text, NSString *language, NSString *lexer) {
	return NppPreviewBody(text, NppPreviewKindFor(language, lexer, nil));
}

static NSString *NppPreviewStyle(BOOL dark) {
	NSString *palette = dark
		? @":root{--fg:#e6edf3;--muted:#8d96a0;--bg:#0d1117;--subtle:#161b22;--border:#30363d;--link:#4493f8;--code:rgba(110,118,129,.4);--note:#4493f8;--tip:#3fb950;--important:#ab7df8;--warning:#d29922;--caution:#f85149;color-scheme:dark}"
		: @":root{--fg:#1f2328;--muted:#59636e;--bg:#ffffff;--subtle:#f6f8fa;--border:#d1d9e0;--link:#0969da;--code:rgba(129,139,152,.12);--note:#0969da;--tip:#1a7f37;--important:#8250df;--warning:#9a6700;--caution:#d1242f;color-scheme:light}";
	NSString *rules = @"body{font:16px/1.6 -apple-system,BlinkMacSystemFont,'Helvetica Neue',sans-serif;color:var(--fg);background:var(--bg);margin:0;padding:28px 32px 64px;max-width:900px;word-wrap:break-word}"
		"h1,h2,h3,h4,h5,h6{margin:24px 0 16px;font-weight:600;line-height:1.25}"
		"h1{font-size:2em;padding-bottom:.3em;border-bottom:1px solid var(--border)}"
		"h2{font-size:1.5em;padding-bottom:.3em;border-bottom:1px solid var(--border)}"
		"h3{font-size:1.25em}h4{font-size:1em}h5{font-size:.875em}h6{font-size:.85em;color:var(--muted)}"
		"body>:first-child{margin-top:0!important}"
		"p,blockquote,ul,ol,dl,table,pre,details,.markdown-alert{margin:0 0 16px}"
		"a{color:var(--link);text-decoration:none}a:hover{text-decoration:underline}"
		"code,pre{font:85% ui-monospace,SFMono-Regular,Menlo,monospace}"
		"code{background:var(--code);padding:.2em .4em;border-radius:6px}"
		"pre{background:var(--subtle);padding:16px;overflow:auto;border-radius:6px;line-height:1.45}"
		"pre code{background:none;padding:0;font-size:100%}"
		"pre.front-matter{color:var(--muted)}"
		"blockquote{padding:0 1em;color:var(--muted);border-left:.25em solid var(--border)}"
		"blockquote>:last-child,.markdown-alert>:last-child,li>:last-child{margin-bottom:0}"
		"ul,ol{padding-left:2em}li+li{margin-top:.25em}li>ul,li>ol{margin:.25em 0 0}"
		"ul.contains-task-list{list-style:none;padding-left:1.2em}li.task-list-item input{margin:0 .3em 0 -1.2em;vertical-align:middle}"
		"hr{height:.25em;padding:0;margin:24px 0;background:var(--border);border:0}"
		"table{border-collapse:collapse;display:block;width:max-content;max-width:100%;overflow:auto}"
		"th,td{padding:6px 13px;border:1px solid var(--border)}th{font-weight:600}"
		"tbody tr:nth-child(2n){background:var(--subtle)}"
		"img{max-width:100%;box-sizing:border-box}"
		"del{color:var(--muted)}"
		".markdown-alert{padding:8px 16px;border-left:.25em solid var(--border)}"
		".markdown-alert-title{font-weight:600;margin-bottom:4px}"
		".markdown-alert-note{border-color:var(--note)}.markdown-alert-note .markdown-alert-title{color:var(--note)}"
		".markdown-alert-tip{border-color:var(--tip)}.markdown-alert-tip .markdown-alert-title{color:var(--tip)}"
		".markdown-alert-important{border-color:var(--important)}.markdown-alert-important .markdown-alert-title{color:var(--important)}"
		".markdown-alert-warning{border-color:var(--warning)}.markdown-alert-warning .markdown-alert-title{color:var(--warning)}"
		".markdown-alert-caution{border-color:var(--caution)}.markdown-alert-caution .markdown-alert-title{color:var(--caution)}";
	NSString *formats = @"body.wide{max-width:none}"
		".data-table{font-size:13px;display:table;width:auto;max-width:none;overflow:visible}"
		".data-table th{position:sticky;top:0;background:var(--subtle);z-index:1}"
		".data-table td,.data-table th{white-space:pre;padding:4px 10px}"
		".data-table .rn{color:var(--muted);text-align:right;font-variant-numeric:tabular-nums;user-select:none}"
		".data-table td.num{text-align:right;font-variant-numeric:tabular-nums}"
		".note{color:var(--muted);font-size:13px}"
		".table-tools{margin:0 0 6px}.table-filter{font:inherit;font-size:13px;padding:3px 8px;border:1px solid var(--border);border-radius:6px;background:var(--bg);color:var(--fg);width:220px}"
		".data-table thead th{cursor:default}.data-table thead th[data-sort=asc]::after{content:' ▲';font-size:10px}.data-table thead th[data-sort=desc]::after{content:' ▼';font-size:10px}"
		".data-table tfoot td{position:sticky;bottom:0;background:var(--subtle);font-weight:600;border-top:2px solid var(--border)}"
		".data-table tr.hidden{display:none}"
		".jk[data-path],.ji[data-path]{cursor:default}.copied{outline:2px solid #2da44e;border-radius:3px}"
		".preview-error{color:var(--caution);font-family:ui-monospace,Menlo,monospace;font-size:13px}"
		".json{font:13px/1.55 ui-monospace,SFMono-Regular,Menlo,monospace}"
		".json details{margin:0}.json summary{cursor:pointer;list-style:none}"
		".json summary::-webkit-details-marker{display:none}"
		".json summary:before{content:'\\25B8';display:inline-block;width:1.1em;color:var(--muted)}"
		".json details[open]>summary:before{content:'\\25BE'}"
		".json details[open]>summary>.jc,.json details[open]>summary>.jp{display:none}.json details:not([open])>summary>.jo{display:none}"
		".json .jclose{padding-left:1.1em}.jp{color:var(--muted)}"
		".json .kids{padding-left:1.4em;border-left:1px solid var(--border);margin-left:.35em}"
		".json .leaf{padding-left:1.1em}"
		".ji{color:var(--muted)}.jc{color:var(--muted)}"
		".svg-wrap{display:flex;justify-content:center;padding:16px;border-radius:6px;background:repeating-conic-gradient(var(--subtle) 0 25%,var(--bg) 0 50%) 0 0/20px 20px}"
		".svg-wrap img{max-width:100%;height:auto}";
	NSString *json = dark ? @".jk{color:#79c0ff}.js{color:#a5d6ff}.jn{color:#ffa657}.jb,.jz{color:#d2a8ff}.hl{color:var(--d)}.xt{color:#7ee787}.xa{color:#79c0ff}" : @".jk{color:#0550ae}.js{color:#0a3069}.jn{color:#953800}.jb,.jz{color:#8250df}.hl{color:var(--l)}.xt{color:#116329}.xa{color:#0550ae}";
	json = [json stringByAppendingString:@".hb{font-weight:600}.hi{font-style:italic}"];
	return [[[palette stringByAppendingString:rules] stringByAppendingString:formats] stringByAppendingString:json];
}

NSString *NppPreviewPage(NSString *text, NppPreviewKind kind, BOOL dark) {
	if (kind == NppPreviewKindHTML && [text.lowercaseString containsString:@"<html"]) {
		return text;
	}
	BOOL wide = kind == NppPreviewKindCSV || kind == NppPreviewKindTSV || kind == NppPreviewKindJSON || kind == NppPreviewKindYAML || kind == NppPreviewKindTOML || kind == NppPreviewKindXML;
	return [NSString stringWithFormat:@"<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"color-scheme\" content=\"%@\"><style>%@</style></head><body%@>%@</body></html>", dark ? @"dark" : @"light", NppPreviewStyle(dark), wide ? @" class=\"wide\"" : @"", NppPreviewBody(text, kind)];
}

// A folder with its links resolved (/tmp -> /private/tmp), or as written when it does not exist.
static NSString *NppResolvedFolder(NSString *path) {
	char resolved[PATH_MAX];
	if (path.length && realpath(path.fileSystemRepresentation, resolved)) {
		NSString *result = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:resolved length:strlen(resolved)];
		if (result.length) {
			return result;
		}
	}
	return path.stringByStandardizingPath;
}

NSURL *NppPreviewTemporaryFolder(void) {
	return [NSURL fileURLWithPath:NppResolvedFolder(NSTemporaryDirectory()) isDirectory:YES];
}

NSURL *NppPreviewReadAccessURL(NSURL *pageFile, NSURL *base) {
	NSString *folder = NppResolvedFolder(pageFile.path.stringByDeletingLastPathComponent);
	if (base.isFileURL && base.path.length) {
		NSArray<NSString *> *a = folder.pathComponents;
		NSArray<NSString *> *b = NppResolvedFolder(base.path).pathComponents;
		NSUInteger n = 0;
		while (n < a.count && n < b.count && [a[n] isEqualToString:b[n]]) {
			n++;
		}
		folder = n > 0 ? [NSString pathWithComponents:[a subarrayWithRange:NSMakeRange(0, n)]] : @"/";
	}
	return [NSURL fileURLWithPath:folder isDirectory:YES];
}

NSString *NppPreviewAdaptivePage(NSString *text, NppPreviewKind kind) {
	if (kind == NppPreviewKindHTML && [text.lowercaseString containsString:@"<html"]) {
		return text;
	}
	BOOL wide = kind == NppPreviewKindCSV || kind == NppPreviewKindTSV || kind == NppPreviewKindJSON || kind == NppPreviewKindYAML || kind == NppPreviewKindTOML || kind == NppPreviewKindXML;
	return [NSString stringWithFormat:@"<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"color-scheme\" content=\"light dark\"><style>%@</style><style media=\"(prefers-color-scheme: dark)\">%@</style><style>.table-tools{display:none}.data-table thead th{cursor:auto}</style></head><body%@>%@</body></html>", NppPreviewStyle(NO), NppPreviewStyle(YES), wide ? @" class=\"wide\"" : @"", NppPreviewBody(text, kind)];
}

NSString *NppPreviewHTML(NSString *text, NSString *language, NSString *lexer, BOOL dark) {
	return NppPreviewPage(text, NppPreviewKindFor(language, lexer, nil), dark);
}

#pragma mark - Remote content

static NSString *const kNppLoadRemoteContentKey = @"loadRemotePreviewContent";

BOOL NppPreviewLoadsRemoteContent(void) {
	return [[NSUserDefaults standardUserDefaults] boolForKey:kNppLoadRemoteContentKey];
}

void NppPreviewSetLoadsRemoteContent(BOOL on) {
	[[NSUserDefaults standardUserDefaults] setBool:on forKey:kNppLoadRemoteContentKey];
}

NSString *NppPreviewRemoteBlockRulesJSON(void) {
	return @"[{\"trigger\":{\"url-filter\":\"^https?://\"},\"action\":{\"type\":\"block\"}}]";
}
