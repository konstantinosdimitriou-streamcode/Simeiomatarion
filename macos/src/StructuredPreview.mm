// Collapsible trees for YAML, TOML and XML documents, drawn like the JSON tree:
// every key carries data-path (double-click copies it) and every node
// data-line (double-click jumps to the source line).

#import "PreviewHTML.h"

static const NSUInteger kNppTreeNodeLimit = 200000;

typedef NS_ENUM(NSInteger, NppTreeType) {
	NppTreeObject,
	NppTreeArray,
	NppTreeScalar,
};

@interface NppTreeNode : NSObject
@property (nonatomic, assign) NppTreeType type;
@property (nonatomic, copy) NSString *scalar;      // display text for scalars
@property (nonatomic, copy) NSString *scalarClass; // js, jn, jb, jz
@property (nonatomic, assign) NSInteger line;      // 0-based, -1 when unknown
@property (nonatomic, strong) NSMutableArray<NSString *> *keys;
@property (nonatomic, strong) NSMutableArray<NppTreeNode *> *children;
@property (nonatomic, copy) NSString *labelHTML;   // XML: the element's start tag
@property (nonatomic, copy) NSString *pathName;    // XML: the step in the path
@end

@implementation NppTreeNode
+ (instancetype)nodeOfType:(NppTreeType)type line:(NSInteger)line {
	NppTreeNode *node = [NppTreeNode new];
	node.type = type;
	node.line = line;
	node.keys = [NSMutableArray array];
	node.children = [NSMutableArray array];
	return node;
}
+ (instancetype)scalar:(NSString *)text cls:(NSString *)cls line:(NSInteger)line {
	NppTreeNode *node = [self nodeOfType:NppTreeScalar line:line];
	node.scalar = text ?: @"";
	node.scalarClass = cls ?: @"js";
	return node;
}
- (NppTreeNode *)childForKey:(NSString *)key {
	NSUInteger index = [self.keys indexOfObject:key];
	return index == NSNotFound ? nil : self.children[index];
}
- (void)setChild:(NppTreeNode *)child forKey:(NSString *)key {
	NSUInteger index = [self.keys indexOfObject:key];
	if (index == NSNotFound) {
		[self.keys addObject:key];
		[self.children addObject:child];
	} else {
		self.children[index] = child;
	}
}
- (void)addItem:(NppTreeNode *)child {
	[self.keys addObject:@""];
	[self.children addObject:child];
}
@end

#pragma mark - Rendering

static NSString *NppTreeEscape(NSString *text) {
	NSMutableString *out = [NSMutableString stringWithCapacity:text.length];
	for (NSUInteger index = 0; index < text.length; index++) {
		unichar c = [text characterAtIndex:index];
		switch (c) {
		case '&': [out appendString:@"&amp;"]; break;
		case '<': [out appendString:@"&lt;"]; break;
		case '>': [out appendString:@"&gt;"]; break;
		case '"': [out appendString:@"&quot;"]; break;
		default: [out appendFormat:@"%C", c]; break;
		}
	}
	return out;
}

static NSString *NppTreeChildPath(NSString *parent, NSString *key, NSUInteger index, BOOL object) {
	if (!object) {
		return [NSString stringWithFormat:@"%@[%lu]", parent, (unsigned long)index];
	}
	NSRegularExpression *identifier = [NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z_$][A-Za-z0-9_$]*$" options:0 error:nil];
	if ([identifier firstMatchInString:key options:0 range:NSMakeRange(0, key.length)]) {
		return parent.length ? [NSString stringWithFormat:@"%@.%@", parent, key] : key;
	}
	NSData *quoted = [NSJSONSerialization dataWithJSONObject:@[key] options:0 error:nil];
	NSString *literal = quoted ? [[NSString alloc] initWithData:quoted encoding:NSUTF8StringEncoding] : @"[\"\"]";
	return [parent stringByAppendingString:literal];
}

static void NppTreeRender(NppTreeNode *node, NSString *keyHTML, NSString *path, NSUInteger depth, NSMutableString *out) {
	NSString *line = node.line >= 0 ? [NSString stringWithFormat:@" data-line=\"%ld\"", (long)node.line] : @"";
	NSString *labelHTML = node.labelHTML;
	NSRange tag = labelHTML.length && path.length ? [labelHTML rangeOfString:@"<span class=\"xt\">"] : NSMakeRange(NSNotFound, 0);
	if (tag.location != NSNotFound) {
		labelHTML = [labelHTML stringByReplacingCharactersInRange:tag withString:[NSString stringWithFormat:@"<span class=\"xt\" data-path=\"%@\" title=\"Double-click to copy the path\">", NppTreeEscape(path)]];
	}
	NSString *label = labelHTML ? [keyHTML stringByAppendingString:labelHTML] : keyHTML;
	if (node.type == NppTreeScalar) {
		NSString *text = NppTreeEscape(node.scalar);
		if ([node.scalarClass isEqualToString:@"js"] && !node.labelHTML) {
			text = [NSString stringWithFormat:@"\"%@\"", [text stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"]];
		}
		[out appendFormat:@"<div class=\"leaf\"%@>%@<span class=\"%@\">%@</span></div>\n", line, label, node.scalarClass, text];
		return;
	}
	BOOL object = node.type == NppTreeObject;
	if (node.children.count == 0 && !node.labelHTML) {
		[out appendFormat:@"<div class=\"leaf\"%@>%@<span class=\"jc\">%@</span></div>\n", line, label, object ? @"{}" : @"[]"];
		return;
	}
	NSMutableString *children = [NSMutableString string];
	for (NSUInteger index = 0; index < node.children.count; index++) {
		NppTreeNode *child = node.children[index];
		NSString *childPath;
		NSString *childKey;
		if (child.pathName) {
			childPath = [path stringByAppendingString:child.pathName];
			childKey = @"";
		} else if (object) {
			NSString *key = node.keys[index];
			childPath = NppTreeChildPath(path, key, index, YES);
			childKey = [NSString stringWithFormat:@"<span class=\"jk\" data-path=\"%@\" title=\"Double-click to copy the path\">%@</span>: ", NppTreeEscape(childPath), NppTreeEscape(key)];
		} else {
			childPath = NppTreeChildPath(path, nil, index, NO);
			childKey = [NSString stringWithFormat:@"<span class=\"ji\" data-path=\"%@\" title=\"Double-click to copy the path\">%lu</span>: ", NppTreeEscape(childPath), (unsigned long)index];
		}
		NppTreeRender(child, childKey, childPath, depth + 1, children);
	}
	NSString *summary;
	if (node.labelHTML) {
		summary = node.children.count ? [NSString stringWithFormat:@" <span class=\"jc\">%lu %@</span>", (unsigned long)node.children.count, node.children.count == 1 ? @"child" : @"children"] : @"";
		if (node.children.count == 0) {
			[out appendFormat:@"<div class=\"leaf\"%@>%@</div>\n", line, label];
			return;
		}
	} else {
		NSUInteger count = node.children.count;
		summary = object ? [NSString stringWithFormat:@"<span class=\"jc\">{ %lu %@ }</span>", (unsigned long)count, count == 1 ? @"key" : @"keys"] : [NSString stringWithFormat:@"<span class=\"jc\">[ %lu %@ ]</span>", (unsigned long)count, count == 1 ? @"item" : @"items"];
	}
	[out appendFormat:@"<details%@%@><summary>%@%@</summary><div class=\"kids\">\n%@</div></details>\n", depth < 2 ? @" open" : @"", line, label, summary, children];
}

static NSString *NppTreeHTML(NppTreeNode *root, NSString *rootPath) {
	NSMutableString *tree = [NSMutableString string];
	NppTreeRender(root, @"", rootPath ?: @"", 0, tree);
	return [NSString stringWithFormat:@"<div class=\"json\">\n%@</div>\n", tree];
}

static NSString *NppTreeError(NSString *format, NSString *message, NSUInteger line, NSUInteger column) {
	(void)format;
	NSString *where = column ? [NSString stringWithFormat:@"line %lu, column %lu", (unsigned long)line, (unsigned long)column] : [NSString stringWithFormat:@"line %lu", (unsigned long)line];
	NSString *text = message.length ? [[[message substringToIndex:1] uppercaseString] stringByAppendingString:[message substringFromIndex:1]] : @"Error";
	return [NSString stringWithFormat:@"<p class=\"preview-error\">%@ at %@.</p>\n", NppTreeEscape(text), where];
}

#pragma mark - Scalars

static NSRegularExpression *NppTreeRegex(NSString *pattern) {
	return [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
}

static BOOL NppTreeMatches(NSRegularExpression *regex, NSString *text) {
	return [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

static NSString *NppUnescapeDoubleQuoted(NSString *body) {
	NSMutableString *out = [NSMutableString string];
	for (NSUInteger index = 0; index < body.length; index++) {
		unichar c = [body characterAtIndex:index];
		if (c != '\\' || index + 1 >= body.length) {
			[out appendFormat:@"%C", c];
			continue;
		}
		unichar next = [body characterAtIndex:++index];
		switch (next) {
		case 'n': [out appendString:@"\n"]; break;
		case 't': [out appendString:@"\t"]; break;
		case 'r': [out appendString:@"\r"]; break;
		case '0': [out appendString:@"\\0"]; break;
		case 'u':
		case 'U': {
			NSUInteger digits = next == 'u' ? 4 : 8;
			if (index + digits < body.length) {
				unsigned value = 0;
				NSScanner *scanner = [NSScanner scannerWithString:[body substringWithRange:NSMakeRange(index + 1, digits)]];
				if ([scanner scanHexInt:&value]) {
					UTF32Char scalar = value;
					NSString *character = [[NSString alloc] initWithBytes:&scalar length:4 encoding:NSUTF32LittleEndianStringEncoding];
					[out appendString:character ?: @""];
					index += digits;
					break;
				}
			}
			[out appendFormat:@"\\%C", next];
			break;
		}
		default: [out appendFormat:@"%C", next]; break;
		}
	}
	return out;
}

// A YAML plain or quoted scalar.
static NppTreeNode *NppYAMLScalar(NSString *raw, NSInteger line) {
	NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	// Tags and anchors are shown on the value, not interpreted.
	while ([text hasPrefix:@"!"] || [text hasPrefix:@"&"]) {
		NSRange space = [text rangeOfString:@" "];
		if (space.location == NSNotFound) {
			return [NppTreeNode scalar:@"" cls:@"jz" line:line];
		}
		text = [[text substringFromIndex:space.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	}
	if (text.length >= 2 && [text hasPrefix:@"\""] && [text hasSuffix:@"\""]) {
		return [NppTreeNode scalar:NppUnescapeDoubleQuoted([text substringWithRange:NSMakeRange(1, text.length - 2)]) cls:@"js" line:line];
	}
	if (text.length >= 2 && [text hasPrefix:@"'"] && [text hasSuffix:@"'"]) {
		return [NppTreeNode scalar:[[text substringWithRange:NSMakeRange(1, text.length - 2)] stringByReplacingOccurrencesOfString:@"''" withString:@"'"] cls:@"js" line:line];
	}
	static NSRegularExpression *number;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		number = NppTreeRegex(@"^(?:[-+]?(?:[0-9][0-9_]*)(?:\\.[0-9_]*)?(?:[eE][-+]?[0-9]+)?|[-+]?\\.[0-9]+|0x[0-9a-fA-F]+|0o[0-7]+|[-+]?\\.(?:inf|Inf|INF)|\\.(?:nan|NaN|NAN))$");
	});
	if (text.length == 0 || [@[@"~", @"null", @"Null", @"NULL"] containsObject:text]) {
		return [NppTreeNode scalar:text.length ? text : @"null" cls:@"jz" line:line];
	}
	if ([@[@"true", @"false", @"True", @"False", @"TRUE", @"FALSE"] containsObject:text]) {
		return [NppTreeNode scalar:text cls:@"jb" line:line];
	}
	if (NppTreeMatches(number, text)) {
		return [NppTreeNode scalar:text cls:@"jn" line:line];
	}
	if ([text hasPrefix:@"*"]) {
		return [NppTreeNode scalar:text cls:@"jz" line:line];
	}
	return [NppTreeNode scalar:text cls:@"js" line:line];
}

#pragma mark - YAML

typedef struct {
	NSString *text;
	NSUInteger index;
	NSInteger line;
	NSString *error;
} NppFlowReader;

static void NppFlowSkip(NppFlowReader *reader) {
	while (reader->index < reader->text.length) {
		unichar c = [reader->text characterAtIndex:reader->index];
		if (c == '\n' || c == ' ' || c == '\t' || c == '\r') {
			reader->index++;
		} else {
			break;
		}
	}
}

static NppTreeNode *NppFlowValue(NppFlowReader *reader, NSUInteger depth);

static NSString *NppFlowPlain(NppFlowReader *reader, BOOL key) {
	NSUInteger start = reader->index;
	unichar quote = reader->index < reader->text.length ? [reader->text characterAtIndex:reader->index] : 0;
	if (quote == '"' || quote == '\'') {
		reader->index++;
		while (reader->index < reader->text.length) {
			unichar c = [reader->text characterAtIndex:reader->index];
			if (quote == '"' && c == '\\') {
				reader->index += 2;
				continue;
			}
			reader->index++;
			if (c == quote) {
				if (quote == '\'' && reader->index < reader->text.length && [reader->text characterAtIndex:reader->index] == '\'') {
					reader->index++;
					continue;
				}
				break;
			}
		}
		return [reader->text substringWithRange:NSMakeRange(start, MIN(reader->index, reader->text.length) - start)];
	}
	while (reader->index < reader->text.length) {
		unichar c = [reader->text characterAtIndex:reader->index];
		if (c == ',' || c == ']' || c == '}' || c == '[' || c == '{') {
			break;
		}
		if (key && c == ':' && (reader->index + 1 >= reader->text.length || [@" \n\t,]}" rangeOfString:[reader->text substringWithRange:NSMakeRange(reader->index + 1, 1)]].location != NSNotFound)) {
			break;
		}
		reader->index++;
	}
	return [[reader->text substringWithRange:NSMakeRange(start, reader->index - start)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NppTreeNode *NppFlowValue(NppFlowReader *reader, NSUInteger depth) {
	NppFlowSkip(reader);
	if (reader->index >= reader->text.length || depth > 200) {
		reader->error = @"unfinished [ ] or { }";
		return nil;
	}
	unichar c = [reader->text characterAtIndex:reader->index];
	if (c == '[' || c == '{') {
		BOOL object = c == '{';
		unichar close = object ? '}' : ']';
		NppTreeNode *node = [NppTreeNode nodeOfType:object ? NppTreeObject : NppTreeArray line:reader->line];
		reader->index++;
		while (!reader->error) {
			NppFlowSkip(reader);
			if (reader->index >= reader->text.length) {
				reader->error = @"unfinished [ ] or { }";
				return nil;
			}
			if ([reader->text characterAtIndex:reader->index] == close) {
				reader->index++;
				return node;
			}
			if (object) {
				NSString *key = NppFlowPlain(reader, YES);
				NppFlowSkip(reader);
				NppTreeNode *value;
				if (reader->index < reader->text.length && [reader->text characterAtIndex:reader->index] == ':') {
					reader->index++;
					value = NppFlowValue(reader, depth + 1);
				} else {
					value = [NppTreeNode scalar:@"null" cls:@"jz" line:reader->line];
				}
				if (!value) {
					return nil;
				}
				[node setChild:value forKey:NppYAMLScalar(key, reader->line).scalar];
			} else {
				NppTreeNode *value = NppFlowValue(reader, depth + 1);
				if (!value) {
					return nil;
				}
				[node addItem:value];
			}
			NppFlowSkip(reader);
			if (reader->index < reader->text.length && [reader->text characterAtIndex:reader->index] == ',') {
				reader->index++;
			}
		}
		return nil;
	}
	return NppYAMLScalar(NppFlowPlain(reader, NO), reader->line);
}

@interface NppYAMLParser : NSObject {
@public
	NSMutableArray<NSString *> *_lines; // comments removed
	NSString *_error;
	NSInteger _errorLine;
	NSUInteger _nodes;
}
@end

@implementation NppYAMLParser

static NSInteger NppYAMLIndent(NSString *line) {
	NSInteger indent = 0;
	while (indent < (NSInteger)line.length && [line characterAtIndex:indent] == ' ') {
		indent++;
	}
	return indent;
}

static BOOL NppYAMLBlank(NSString *line) {
	return [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length == 0;
}

// Removes a trailing "# comment" outside quotes.
static NSString *NppYAMLStripComment(NSString *line) {
	unichar quote = 0;
	for (NSUInteger index = 0; index < line.length; index++) {
		unichar c = [line characterAtIndex:index];
		if (quote) {
			if (c == '\\' && quote == '"') {
				index++;
			} else if (c == quote) {
				quote = 0;
			}
			continue;
		}
		if ((c == '"' || c == '\'') && (index == 0 || [@" \t[{,:-" rangeOfString:[line substringWithRange:NSMakeRange(index - 1, 1)]].location != NSNotFound)) {
			quote = c;
		} else if (c == '#' && (index == 0 || [line characterAtIndex:index - 1] == ' ' || [line characterAtIndex:index - 1] == '\t')) {
			return [line substringToIndex:index];
		}
	}
	return line;
}

// The position of the ':' that ends a mapping key on this line, or NSNotFound.
static NSUInteger NppYAMLKeyColon(NSString *content) {
	unichar first = content.length ? [content characterAtIndex:0] : 0;
	NSUInteger start = 0;
	if (first == '"' || first == '\'') {
		for (NSUInteger index = 1; index < content.length; index++) {
			unichar c = [content characterAtIndex:index];
			if (first == '"' && c == '\\') {
				index++;
			} else if (c == first) {
				start = index + 1;
				break;
			}
		}
		if (start == 0) {
			return NSNotFound;
		}
	} else if (first == '[' || first == '{' || first == '-' || first == '|' || first == '>' || first == '*' || first == '&' || first == '!') {
		if (!(first == '-' && content.length > 1 && [content characterAtIndex:1] != ' ')) {
			return NSNotFound;
		}
	}
	for (NSUInteger index = start; index < content.length; index++) {
		if ([content characterAtIndex:index] == ':' && (index + 1 == content.length || [content characterAtIndex:index + 1] == ' ' || [content characterAtIndex:index + 1] == '\t')) {
			return index;
		}
	}
	return NSNotFound;
}

- (NSInteger)nextLine:(NSInteger)index {
	while (index < (NSInteger)_lines.count && NppYAMLBlank(_lines[index])) {
		index++;
	}
	return index;
}

- (void)fail:(NSString *)message line:(NSInteger)line {
	if (!_error) {
		_error = message;
		_errorLine = line;
	}
}

// Parses the value that starts at line *index with the given indent.
- (NppTreeNode *)parseBlockAt:(NSInteger *)index indent:(NSInteger)indent depth:(NSUInteger)depth {
	NSInteger i = [self nextLine:*index];
	if (i >= (NSInteger)_lines.count || depth > 200 || ++_nodes > kNppTreeNodeLimit) {
		if (_nodes > kNppTreeNodeLimit) {
			[self fail:@"too-large" line:i];
		}
		*index = i;
		return [NppTreeNode scalar:@"null" cls:@"jz" line:i];
	}
	NSString *line = _lines[i];
	NSInteger lineIndent = NppYAMLIndent(line);
	NSString *content = [line substringFromIndex:lineIndent];
	if ([content isEqualToString:@"-"] || [content hasPrefix:@"- "]) {
		return [self parseSequenceAt:index indent:lineIndent depth:depth];
	}
	if (NppYAMLKeyColon(content) != NSNotFound) {
		return [self parseMappingAt:index indent:lineIndent depth:depth];
	}
	if ([content hasPrefix:@"["] || [content hasPrefix:@"{"]) {
		return [self parseFlowAt:index];
	}
	// A plain scalar, possibly folded over several lines.
	NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:content];
	NSInteger j = i + 1;
	while (j < (NSInteger)_lines.count && !NppYAMLBlank(_lines[j]) && NppYAMLIndent(_lines[j]) >= lineIndent && NppYAMLKeyColon([_lines[j] substringFromIndex:NppYAMLIndent(_lines[j])]) == NSNotFound && ![[_lines[j] substringFromIndex:NppYAMLIndent(_lines[j])] hasPrefix:@"- "]) {
		[parts addObject:[_lines[j] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
		j++;
	}
	*index = j;
	return NppYAMLScalar([parts componentsJoinedByString:@" "], i);
}

- (NppTreeNode *)parseFlowAt:(NSInteger *)index {
	NSInteger i = [self nextLine:*index];
	NSMutableString *text = [NSMutableString string];
	NSInteger j = i;
	NppTreeNode *node = nil;
	while (j < (NSInteger)_lines.count) {
		[text appendString:_lines[j]];
		[text appendString:@"\n"];
		j++;
		NppFlowReader reader = {text, 0, i, nil};
		node = NppFlowValue(&reader, 0);
		if (node) {
			break;
		}
	}
	*index = j;
	if (!node) {
		[self fail:@"unfinished [ ] or { }" line:i];
		return [NppTreeNode scalar:@"" cls:@"jz" line:i];
	}
	return node;
}

- (NppTreeNode *)parseBlockScalarAt:(NSInteger *)index header:(NSString *)header parentIndent:(NSInteger)parentIndent line:(NSInteger)line {
	BOOL folded = [header hasPrefix:@">"];
	BOOL strip = [header containsString:@"-"];
	BOOL keep = [header containsString:@"+"];
	NSInteger j = *index;
	NSInteger blockIndent = -1;
	NSMutableArray<NSString *> *parts = [NSMutableArray array];
	while (j < (NSInteger)_lines.count) {
		NSString *raw = _lines[j];
		if (NppYAMLBlank(raw)) {
			[parts addObject:@""];
			j++;
			continue;
		}
		NSInteger indent = NppYAMLIndent(raw);
		if (indent <= parentIndent) {
			break;
		}
		if (blockIndent < 0) {
			blockIndent = indent;
		}
		if (indent < blockIndent) {
			break;
		}
		[parts addObject:[raw substringFromIndex:blockIndent]];
		j++;
	}
	NSInteger trailing = 0;
	while (parts.count && [parts.lastObject isEqualToString:@""]) {
		[parts removeLastObject];
		trailing++;
	}
	*index = j;
	NSString *text;
	if (folded) {
		NSMutableString *joined = [NSMutableString string];
		for (NSUInteger k = 0; k < parts.count; k++) {
			NSString *part = parts[k];
			if (k > 0) {
				[joined appendString:(part.length == 0 || [parts[k - 1] length] == 0 || [part hasPrefix:@" "]) ? @"\n" : @" "];
			}
			[joined appendString:part];
		}
		text = joined;
	} else {
		text = [parts componentsJoinedByString:@"\n"];
	}
	if (!strip) {
		text = [text stringByAppendingString:keep ? [@"" stringByPaddingToLength:MAX((NSInteger)1, trailing + 1) withString:@"\n" startingAtIndex:0] : @"\n"];
	}
	return [NppTreeNode scalar:text cls:@"js" line:line];
}

// The value after "key:" or "- " on the same line, or on the following lines.
- (NppTreeNode *)parseValue:(NSString *)rest at:(NSInteger *)index line:(NSInteger)i indent:(NSInteger)indent depth:(NSUInteger)depth sequenceAllowedAtIndent:(BOOL)sameIndentSequence {
	NSString *value = [rest stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	// Anchors and tags alone on the line introduce a nested value.
	NSString *prefix = @"";
	while (value.length && ([value hasPrefix:@"&"] || [value hasPrefix:@"!"])) {
		NSRange space = [value rangeOfString:@" "];
		if (space.location == NSNotFound) {
			prefix = value;
			value = @"";
			break;
		}
		value = [[value substringFromIndex:space.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	}
	(void)prefix;
	*index = i + 1;
	if (value.length == 0) {
		NSInteger next = [self nextLine:*index];
		if (next < (NSInteger)_lines.count) {
			NSInteger nextIndent = NppYAMLIndent(_lines[next]);
			NSString *nextContent = [_lines[next] substringFromIndex:nextIndent];
			BOOL sequence = [nextContent hasPrefix:@"- "] || [nextContent isEqualToString:@"-"];
			if (nextIndent > indent || (sameIndentSequence && nextIndent == indent && sequence)) {
				return [self parseBlockAt:index indent:nextIndent depth:depth + 1];
			}
		}
		return [NppTreeNode scalar:@"null" cls:@"jz" line:i];
	}
	if ([value hasPrefix:@"|"] || [value hasPrefix:@">"]) {
		return [self parseBlockScalarAt:index header:value parentIndent:indent line:i];
	}
	if ([value hasPrefix:@"["] || [value hasPrefix:@"{"]) {
		NSInteger j = i;
		NSMutableString *text = [NSMutableString stringWithFormat:@"%@\n", value];
		while (YES) {
			NppFlowReader reader = {text, 0, i, nil};
			NppTreeNode *node = NppFlowValue(&reader, 0);
			if (node) {
				*index = j + 1;
				return node;
			}
			j++;
			if (j >= (NSInteger)_lines.count) {
				[self fail:@"unfinished [ ] or { }" line:i];
				*index = j;
				return [NppTreeNode scalar:@"" cls:@"jz" line:i];
			}
			[text appendFormat:@"%@\n", _lines[j]];
		}
	}
	// Plain scalars may continue on more-indented lines.
	NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:value];
	NSInteger j = i + 1;
	BOOL quoted = [value hasPrefix:@"\""] || [value hasPrefix:@"'"];
	while (j < (NSInteger)_lines.count && !NppYAMLBlank(_lines[j]) && NppYAMLIndent(_lines[j]) > indent) {
		NSString *more = [_lines[j] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
		if (!quoted && (NppYAMLKeyColon(more) != NSNotFound || [more hasPrefix:@"- "])) {
			break;
		}
		[parts addObject:more];
		j++;
	}
	*index = j;
	return NppYAMLScalar([parts componentsJoinedByString:@" "], i);
}

- (NppTreeNode *)parseMappingAt:(NSInteger *)index indent:(NSInteger)indent depth:(NSUInteger)depth {
	NSInteger i = [self nextLine:*index];
	NppTreeNode *map = [NppTreeNode nodeOfType:NppTreeObject line:i];
	while (!_error) {
		i = [self nextLine:i];
		if (i >= (NSInteger)_lines.count) {
			break;
		}
		NSString *line = _lines[i];
		NSInteger lineIndent = NppYAMLIndent(line);
		if (lineIndent < indent) {
			break;
		}
		if (lineIndent > indent) {
			[self fail:@"unexpected indentation" line:i];
			break;
		}
		NSString *content = [line substringFromIndex:lineIndent];
		NSUInteger colon = NppYAMLKeyColon(content);
		if (colon == NSNotFound) {
			if ([content hasPrefix:@"- "] || [content isEqualToString:@"-"]) {
				break;
			}
			[self fail:@"expected \"key: value\"" line:i];
			break;
		}
		NSString *key = NppYAMLScalar([content substringToIndex:colon], i).scalar;
		NSInteger next = i;
		NppTreeNode *value = [self parseValue:[content substringFromIndex:colon + 1] at:&next line:i indent:indent depth:depth sequenceAllowedAtIndent:YES];
		if ([key isEqualToString:@"<<"] && value.type == NppTreeObject) {
			for (NSUInteger k = 0; k < value.keys.count; k++) {
				if (![map childForKey:value.keys[k]]) {
					[map setChild:value.children[k] forKey:value.keys[k]];
				}
			}
		} else {
			[map setChild:value forKey:key];
		}
		i = next;
	}
	*index = i;
	return map;
}

- (NppTreeNode *)parseSequenceAt:(NSInteger *)index indent:(NSInteger)indent depth:(NSUInteger)depth {
	NSInteger i = [self nextLine:*index];
	NppTreeNode *list = [NppTreeNode nodeOfType:NppTreeArray line:i];
	while (!_error) {
		i = [self nextLine:i];
		if (i >= (NSInteger)_lines.count) {
			break;
		}
		NSString *line = _lines[i];
		NSInteger lineIndent = NppYAMLIndent(line);
		NSString *content = [line substringFromIndex:lineIndent];
		if (lineIndent != indent || !([content hasPrefix:@"- "] || [content isEqualToString:@"-"])) {
			if (lineIndent > indent) {
				[self fail:@"unexpected indentation" line:i];
			}
			break;
		}
		NSString *rest = content.length > 2 ? [content substringFromIndex:2] : @"";
		NSInteger itemIndent = indent + 2 + NppYAMLIndent(rest);
		NSString *item = [rest stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
		NSInteger next = i;
		NppTreeNode *value;
		if (item.length && (NppYAMLKeyColon(item) != NSNotFound || [item hasPrefix:@"- "])) {
			// "- key: value" starts a nested block at the item's column.
			_lines[i] = [[@"" stringByPaddingToLength:itemIndent withString:@" " startingAtIndex:0] stringByAppendingString:item];
			value = [self parseBlockAt:&next indent:itemIndent depth:depth + 1];
		} else {
			value = [self parseValue:item at:&next line:i indent:indent depth:depth sequenceAllowedAtIndent:NO];
		}
		[list addItem:value];
		i = next;
	}
	*index = i;
	return list;
}

@end

NSString *NppYAMLHTML(NSString *yaml) {
	NSString *source = [yaml ?: @"" stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	NSArray<NSString *> *raw = [source componentsSeparatedByString:@"\n"];
	// Split into documents at "---" lines.
	NSMutableArray<NSMutableArray<NSString *> *> *documents = [NSMutableArray array];
	NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
	NSMutableArray<NSString *> *current = [NSMutableArray array];
	NSInteger currentStart = 0;
	for (NSUInteger index = 0; index < raw.count; index++) {
		NSString *line = [raw[index] stringByReplacingOccurrencesOfString:@"\t" withString:@"  "];
		if ([line hasPrefix:@"---"] && (line.length == 3 || [line characterAtIndex:3] == ' ')) {
			if ([current indexOfObjectPassingTest:^BOOL(NSString *l, NSUInteger i, BOOL *s) { (void)i; (void)s; return !NppYAMLBlank(l); }] != NSNotFound) {
				[documents addObject:current];
				[starts addObject:@(currentStart)];
			}
			current = [NSMutableArray array];
			currentStart = index + 1;
			NSString *rest = [line substringFromIndex:3];
			if (!NppYAMLBlank(NppYAMLStripComment(rest))) {
				[current addObject:rest];
				currentStart = index;
			}
			continue;
		}
		if ([line hasPrefix:@"..."] || [line hasPrefix:@"%"]) {
			[current addObject:@""];
			continue;
		}
		[current addObject:NppYAMLStripComment(line)];
	}
	if ([current indexOfObjectPassingTest:^BOOL(NSString *l, NSUInteger i, BOOL *s) { (void)i; (void)s; return !NppYAMLBlank(l); }] != NSNotFound) {
		[documents addObject:current];
		[starts addObject:@(currentStart)];
	}
	if (documents.count == 0) {
		return @"<p class=\"note\">This file is empty.</p>";
	}
	NppTreeNode *root = documents.count > 1 ? [NppTreeNode nodeOfType:NppTreeArray line:0] : nil;
	NppTreeNode *single = nil;
	for (NSUInteger d = 0; d < documents.count; d++) {
		NppYAMLParser *parser = [NppYAMLParser new];
		NSInteger offset = starts[d].integerValue;
		parser->_lines = documents[d];
		NSInteger index = 0;
		NppTreeNode *node = [parser parseBlockAt:&index indent:0 depth:0];
		NSInteger rest = [parser nextLine:index];
		if (!parser->_error && rest < (NSInteger)parser->_lines.count) {
			[parser fail:NppYAMLIndent(parser->_lines[rest]) > 0 ? @"unexpected indentation" : @"unexpected text" line:rest];
		}
		if ([parser->_error isEqualToString:@"too-large"]) {
			return [NSString stringWithFormat:@"<p class=\"note\">This YAML has more than %lu values, too many to show as a tree.</p>", (unsigned long)kNppTreeNodeLimit];
		}
		if (parser->_error) {
			return NppTreeError(@"YAML", parser->_error, (NSUInteger)(parser->_errorLine + offset + 1), 0);
		}
		// Shift line numbers to the whole file.
		NSMutableArray<NppTreeNode *> *stack = [NSMutableArray arrayWithObject:node];
		while (stack.count) {
			NppTreeNode *top = stack.lastObject;
			[stack removeLastObject];
			top.line = top.line >= 0 ? top.line + offset : -1;
			[stack addObjectsFromArray:top.children];
		}
		if (root) {
			[root addItem:node];
		} else {
			single = node;
		}
	}
	NSString *note = root ? [NSString stringWithFormat:@"<p class=\"note\">%lu documents</p>\n", (unsigned long)documents.count] : @"";
	return [note stringByAppendingString:NppTreeHTML(root ?: single, @"")];
}

#pragma mark - TOML

typedef struct {
	NSString *text;
	NSUInteger index;
	NSInteger line;
	NSString *error;
	NSUInteger nodes;
} NppTOMLReader;

static unichar NppTOMLPeek(NppTOMLReader *r, NSUInteger ahead) {
	return r->index + ahead < r->text.length ? [r->text characterAtIndex:r->index + ahead] : 0;
}

static void NppTOMLAdvance(NppTOMLReader *r) {
	if (r->index < r->text.length) {
		if ([r->text characterAtIndex:r->index] == '\n') {
			r->line++;
		}
		r->index++;
	}
}

static void NppTOMLSpaces(NppTOMLReader *r) {
	while (NppTOMLPeek(r, 0) == ' ' || NppTOMLPeek(r, 0) == '\t') {
		NppTOMLAdvance(r);
	}
}

static void NppTOMLComment(NppTOMLReader *r) {
	if (NppTOMLPeek(r, 0) == '#') {
		while (r->index < r->text.length && NppTOMLPeek(r, 0) != '\n') {
			NppTOMLAdvance(r);
		}
	}
}

// Spaces, newlines and comments (inside arrays).
static void NppTOMLBlank(NppTOMLReader *r) {
	while (r->index < r->text.length) {
		unichar c = NppTOMLPeek(r, 0);
		if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
			NppTOMLAdvance(r);
		} else if (c == '#') {
			NppTOMLComment(r);
		} else {
			break;
		}
	}
}

static void NppTOMLFail(NppTOMLReader *r, NSString *message) {
	if (!r->error) {
		r->error = message;
	}
}

static NSString *NppTOMLString(NppTOMLReader *r) {
	unichar quote = NppTOMLPeek(r, 0);
	BOOL multiline = NppTOMLPeek(r, 1) == quote && NppTOMLPeek(r, 2) == quote;
	NSUInteger skip = multiline ? 3 : 1;
	for (NSUInteger k = 0; k < skip; k++) {
		NppTOMLAdvance(r);
	}
	if (multiline && NppTOMLPeek(r, 0) == '\n') {
		NppTOMLAdvance(r);
	} else if (multiline && NppTOMLPeek(r, 0) == '\r' && NppTOMLPeek(r, 1) == '\n') {
		NppTOMLAdvance(r);
		NppTOMLAdvance(r);
	}
	NSUInteger start = r->index;
	while (r->index < r->text.length) {
		unichar c = NppTOMLPeek(r, 0);
		if (c == '\\' && quote == '"') {
			NppTOMLAdvance(r);
			NppTOMLAdvance(r);
			continue;
		}
		if (c == '\n' && !multiline) {
			NppTOMLFail(r, @"unfinished string");
			return nil;
		}
		if (c == quote && (!multiline || (NppTOMLPeek(r, 1) == quote && NppTOMLPeek(r, 2) == quote && NppTOMLPeek(r, 3) != quote))) {
			NSString *body = [r->text substringWithRange:NSMakeRange(start, r->index - start)];
			for (NSUInteger k = 0; k < skip; k++) {
				NppTOMLAdvance(r);
			}
			if (quote == '\'') {
				return body;
			}
			if (multiline) {
				// A backslash at the end of a line trims the newline and the next line's indentation.
				body = [body stringByReplacingOccurrencesOfString:@"\\\\\\s*\\n\\s*" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, body.length)];
			}
			return NppUnescapeDoubleQuoted(body);
		}
		NppTOMLAdvance(r);
	}
	NppTOMLFail(r, @"unfinished string");
	return nil;
}

static NSArray<NSString *> *NppTOMLKey(NppTOMLReader *r) {
	NSMutableArray<NSString *> *parts = [NSMutableArray array];
	while (!r->error) {
		NppTOMLSpaces(r);
		unichar c = NppTOMLPeek(r, 0);
		if (c == '"' || c == '\'') {
			NSString *part = NppTOMLString(r);
			if (!part) {
				return nil;
			}
			[parts addObject:part];
		} else {
			NSUInteger start = r->index;
			while (r->index < r->text.length) {
				unichar k = NppTOMLPeek(r, 0);
				if ((k >= 'A' && k <= 'Z') || (k >= 'a' && k <= 'z') || (k >= '0' && k <= '9') || k == '_' || k == '-') {
					NppTOMLAdvance(r);
				} else {
					break;
				}
			}
			if (r->index == start) {
				NppTOMLFail(r, @"expected a key");
				return nil;
			}
			[parts addObject:[r->text substringWithRange:NSMakeRange(start, r->index - start)]];
		}
		NppTOMLSpaces(r);
		if (NppTOMLPeek(r, 0) != '.') {
			break;
		}
		NppTOMLAdvance(r);
	}
	return parts;
}

static NppTreeNode *NppTOMLValue(NppTOMLReader *r, NSUInteger depth);

static NppTreeNode *NppTOMLInlineTable(NppTOMLReader *r, NSUInteger depth);

static NppTreeNode *NppTOMLPath(NppTreeNode *table, NSArray<NSString *> *keys, NSUInteger count, NppTOMLReader *r) {
	NppTreeNode *node = table;
	for (NSUInteger k = 0; k < count; k++) {
		NppTreeNode *next = [node childForKey:keys[k]];
		if (!next) {
			next = [NppTreeNode nodeOfType:NppTreeObject line:r->line];
			[node setChild:next forKey:keys[k]];
		} else if (next.type == NppTreeArray && next.children.count && next.children.lastObject.type == NppTreeObject) {
			next = next.children.lastObject; // the latest [[table]]
		} else if (next.type != NppTreeObject) {
			NppTOMLFail(r, [NSString stringWithFormat:@"\"%@\" is already a value", keys[k]]);
			return nil;
		}
		node = next;
	}
	return node;
}

static BOOL NppTOMLKeyValue(NppTOMLReader *r, NppTreeNode *table, NSUInteger depth) {
	NSInteger line = r->line;
	NSArray<NSString *> *keys = NppTOMLKey(r);
	if (!keys) {
		return NO;
	}
	NppTOMLSpaces(r);
	if (NppTOMLPeek(r, 0) != '=') {
		NppTOMLFail(r, @"expected '='");
		return NO;
	}
	NppTOMLAdvance(r);
	NppTreeNode *value = NppTOMLValue(r, depth);
	if (!value) {
		return NO;
	}
	value.line = line;
	NppTreeNode *parent = NppTOMLPath(table, keys, keys.count - 1, r);
	if (!parent) {
		return NO;
	}
	if ([parent childForKey:keys.lastObject]) {
		NppTOMLFail(r, [NSString stringWithFormat:@"\"%@\" is defined twice", keys.lastObject]);
		return NO;
	}
	[parent setChild:value forKey:keys.lastObject];
	return YES;
}

static NppTreeNode *NppTOMLInlineTable(NppTOMLReader *r, NSUInteger depth) {
	NppTreeNode *table = [NppTreeNode nodeOfType:NppTreeObject line:r->line];
	NppTOMLAdvance(r); // {
	NppTOMLBlank(r);
	if (NppTOMLPeek(r, 0) == '}') {
		NppTOMLAdvance(r);
		return table;
	}
	while (!r->error) {
		NppTOMLBlank(r);
		if (!NppTOMLKeyValue(r, table, depth + 1)) {
			return nil;
		}
		NppTOMLBlank(r);
		unichar c = NppTOMLPeek(r, 0);
		NppTOMLAdvance(r);
		if (c == '}') {
			return table;
		}
		if (c != ',') {
			NppTOMLFail(r, @"expected ',' or '}'");
			return nil;
		}
	}
	return nil;
}

static NppTreeNode *NppTOMLValue(NppTOMLReader *r, NSUInteger depth) {
	if (depth > 200 || ++r->nodes > kNppTreeNodeLimit) {
		NppTOMLFail(r, r->nodes > kNppTreeNodeLimit ? @"too-large" : @"nested too deeply");
		return nil;
	}
	NppTOMLSpaces(r);
	unichar c = NppTOMLPeek(r, 0);
	NSInteger line = r->line;
	if (c == '"' || c == '\'') {
		NSString *text = NppTOMLString(r);
		return text ? [NppTreeNode scalar:text cls:@"js" line:line] : nil;
	}
	if (c == '[') {
		NppTreeNode *array = [NppTreeNode nodeOfType:NppTreeArray line:line];
		NppTOMLAdvance(r);
		while (!r->error) {
			NppTOMLBlank(r);
			if (NppTOMLPeek(r, 0) == ']') {
				NppTOMLAdvance(r);
				return array;
			}
			NppTreeNode *item = NppTOMLValue(r, depth + 1);
			if (!item) {
				return nil;
			}
			[array addItem:item];
			NppTOMLBlank(r);
			unichar next = NppTOMLPeek(r, 0);
			if (next == ',') {
				NppTOMLAdvance(r);
			} else if (next != ']') {
				NppTOMLFail(r, @"expected ',' or ']'");
				return nil;
			}
		}
		return nil;
	}
	if (c == '{') {
		return NppTOMLInlineTable(r, depth);
	}
	NSUInteger start = r->index;
	while (r->index < r->text.length) {
		unichar k = NppTOMLPeek(r, 0);
		if (k == ',' || k == ']' || k == '}' || k == '\n' || k == '\r' || k == '#') {
			break;
		}
		NppTOMLAdvance(r);
	}
	NSString *token = [[r->text substringWithRange:NSMakeRange(start, r->index - start)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	if (token.length == 0) {
		NppTOMLFail(r, @"expected a value");
		return nil;
	}
	if ([token isEqualToString:@"true"] || [token isEqualToString:@"false"]) {
		return [NppTreeNode scalar:token cls:@"jb" line:line];
	}
	static NSRegularExpression *number;
	static NSRegularExpression *date;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		number = NppTreeRegex(@"^(?:[-+]?(?:0|[1-9](?:_?[0-9])*)(?:\\.[0-9](?:_?[0-9])*)?(?:[eE][-+]?[0-9](?:_?[0-9])*)?|0x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*|0o[0-7](?:_?[0-7])*|0b[01](?:_?[01])*|[-+]?(?:inf|nan))$");
		date = NppTreeRegex(@"^(?:[0-9]{4}-[0-9]{2}-[0-9]{2}(?:[Tt ][0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:\\.[0-9]+)?)?(?:[Zz]|[-+][0-9]{2}:[0-9]{2})?)?|[0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:\\.[0-9]+)?)?)$");
	});
	if (NppTreeMatches(number, token)) {
		return [NppTreeNode scalar:token cls:@"jn" line:line];
	}
	if (NppTreeMatches(date, token)) {
		return [NppTreeNode scalar:token cls:@"jn" line:line];
	}
	NppTOMLFail(r, [NSString stringWithFormat:@"unexpected value \"%@\"", token.length > 30 ? [[token substringToIndex:30] stringByAppendingString:@"…"] : token]);
	return nil;
}

NSString *NppTOMLHTML(NSString *toml) {
	NSString *source = [toml ?: @"" stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	NppTOMLReader reader = {source, 0, 0, nil, 0};
	NppTOMLReader *r = &reader;
	if (source.length && [source characterAtIndex:0] == 0xFEFF) {
		r->index = 1;
	}
	NppTreeNode *root = [NppTreeNode nodeOfType:NppTreeObject line:0];
	NppTreeNode *table = root;
	while (!r->error) {
		NppTOMLBlank(r);
		if (r->index >= source.length) {
			break;
		}
		if (NppTOMLPeek(r, 0) == '[') {
			BOOL arrayTable = NppTOMLPeek(r, 1) == '[';
			NSInteger line = r->line;
			NppTOMLAdvance(r);
			if (arrayTable) {
				NppTOMLAdvance(r);
			}
			NSArray<NSString *> *keys = NppTOMLKey(r);
			if (!keys) {
				break;
			}
			NppTOMLSpaces(r);
			if (NppTOMLPeek(r, 0) != ']' || (arrayTable && NppTOMLPeek(r, 1) != ']')) {
				NppTOMLFail(r, @"expected ']'");
				break;
			}
			NppTOMLAdvance(r);
			if (arrayTable) {
				NppTOMLAdvance(r);
			}
			NppTreeNode *parent = NppTOMLPath(root, keys, keys.count - 1, r);
			if (!parent) {
				break;
			}
			NppTreeNode *existing = [parent childForKey:keys.lastObject];
			if (arrayTable) {
				if (!existing) {
					existing = [NppTreeNode nodeOfType:NppTreeArray line:line];
					[parent setChild:existing forKey:keys.lastObject];
				} else if (existing.type != NppTreeArray) {
					NppTOMLFail(r, [NSString stringWithFormat:@"\"%@\" is not an array of tables", keys.lastObject]);
					break;
				}
				table = [NppTreeNode nodeOfType:NppTreeObject line:line];
				[existing addItem:table];
			} else {
				if (!existing) {
					existing = [NppTreeNode nodeOfType:NppTreeObject line:line];
					[parent setChild:existing forKey:keys.lastObject];
				} else if (existing.type != NppTreeObject) {
					NppTOMLFail(r, [NSString stringWithFormat:@"\"%@\" is already a value", keys.lastObject]);
					break;
				}
				existing.line = line;
				table = existing;
			}
		} else if (!NppTOMLKeyValue(r, table, 0)) {
			break;
		}
		NppTOMLSpaces(r);
		NppTOMLComment(r);
		if (r->index < source.length && NppTOMLPeek(r, 0) != '\n' && NppTOMLPeek(r, 0) != '\r') {
			NppTOMLFail(r, @"expected the end of the line");
		}
	}
	if ([r->error isEqualToString:@"too-large"]) {
		return [NSString stringWithFormat:@"<p class=\"note\">This TOML has more than %lu values, too many to show as a tree.</p>", (unsigned long)kNppTreeNodeLimit];
	}
	if (r->error) {
		return NppTreeError(@"TOML", r->error, (NSUInteger)r->line + 1, 0);
	}
	if (root.children.count == 0) {
		return @"<p class=\"note\">This file is empty.</p>";
	}
	return NppTreeHTML(root, @"");
}

#pragma mark - XML

@interface NppXMLBuilder : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) NppTreeNode *root;
@property (nonatomic, strong) NSMutableArray<NppTreeNode *> *stack;
@property (nonatomic, strong) NSMutableArray<NSMutableString *> *texts;
@property (nonatomic, assign) NSUInteger nodes;
@property (nonatomic, assign) BOOL tooLarge;
@end

@implementation NppXMLBuilder

- (instancetype)init {
	if ((self = [super init])) {
		_stack = [NSMutableArray array];
		_texts = [NSMutableArray array];
	}
	return self;
}

- (void)flushText {
	NSMutableString *text = self.texts.lastObject;
	NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if (trimmed.length && self.stack.count) {
		NppTreeNode *leaf = [NppTreeNode scalar:trimmed cls:@"js" line:-1];
		leaf.labelHTML = @"";
		leaf.pathName = @"/text()";
		[self.stack.lastObject addItem:leaf];
	}
	[text setString:@""];
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qualified attributes:(NSDictionary<NSString *, NSString *> *)attributes {
	(void)uri;
	if (++self.nodes > kNppTreeNodeLimit) {
		self.tooLarge = YES;
		[parser abortParsing];
		return;
	}
	if (self.texts.count) {
		[self flushText];
	}
	NSString *tag = qualified ?: name;
	NSMutableString *label = [NSMutableString stringWithFormat:@"<span class=\"xt\">&lt;%@</span>", NppTreeEscape(tag)];
	for (NSString *key in attributes) {
		[label appendFormat:@" <span class=\"xa\">%@</span>=<span class=\"js\">\"%@\"</span>", NppTreeEscape(key), NppTreeEscape(attributes[key])];
	}
	[label appendString:@"<span class=\"xt\">&gt;</span>"];
	NppTreeNode *node = [NppTreeNode nodeOfType:NppTreeArray line:MAX((NSInteger)0, parser.lineNumber - 1)];
	node.labelHTML = label;
	node.pathName = tag; // the index is added once the siblings are known
	if (self.stack.count) {
		[self.stack.lastObject addItem:node];
	} else {
		self.root = node;
	}
	[self.stack addObject:node];
	[self.texts addObject:[NSMutableString string]];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qualified {
	(void)parser; (void)name; (void)uri; (void)qualified;
	NppTreeNode *node = self.stack.lastObject;
	NSString *text = [self.texts.lastObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if (node.children.count == 0 && text.length) {
		// <name>text</name> on one line.
		node.type = NppTreeScalar;
		node.scalar = text;
		node.scalarClass = @"js";
	} else {
		[self flushText];
	}
	[self.stack removeLastObject];
	[self.texts removeLastObject];
	// Number repeated names among the children: item[1], item[2].
	NSCountedSet *names = [NSCountedSet set];
	for (NppTreeNode *child in node.children) {
		if (child.pathName && ![child.pathName hasPrefix:@"/"]) {
			[names addObject:child.pathName];
		}
	}
	NSMutableDictionary<NSString *, NSNumber *> *seen = [NSMutableDictionary dictionary];
	for (NppTreeNode *child in node.children) {
		NSString *tag = child.pathName;
		if (!tag || [tag hasPrefix:@"/"]) {
			continue;
		}
		if ([names countForObject:tag] > 1) {
			NSInteger n = seen[tag].integerValue + 1;
			seen[tag] = @(n);
			child.pathName = [NSString stringWithFormat:@"/%@[%ld]", tag, (long)n];
		} else {
			child.pathName = [@"/" stringByAppendingString:tag];
		}
	}
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {
	(void)parser;
	[self.texts.lastObject appendString:string];
}

- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)data {
	(void)parser;
	NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	if (text) {
		[self.texts.lastObject appendString:text];
	}
}

@end

NSString *NppXMLHTML(NSString *xml) {
	NSData *data = [xml ?: @"" dataUsingEncoding:NSUTF8StringEncoding];
	if ([[xml ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] length] == 0) {
		return @"<p class=\"note\">This file is empty.</p>";
	}
	// Re-declare the encoding: the text is UTF-8 now whatever the prolog says.
	NSString *text = xml;
	NSRegularExpression *prolog = NppTreeRegex(@"^(\\s*<\\?xml[^>]*?)\\sencoding=[\"'][^\"']*[\"']");
	text = [prolog stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@"$1"];
	data = [text dataUsingEncoding:NSUTF8StringEncoding];
	NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
	parser.shouldResolveExternalEntities = NO;
	parser.shouldProcessNamespaces = NO;
	NppXMLBuilder *builder = [NppXMLBuilder new];
	parser.delegate = builder;
	BOOL ok = [parser parse];
	if (builder.tooLarge) {
		return [NSString stringWithFormat:@"<p class=\"note\">This XML has more than %lu elements, too many to show as a tree.</p>", (unsigned long)kNppTreeNodeLimit];
	}
	if (!ok || !builder.root) {
		NSString *message = parser.parserError.localizedDescription ?: @"unexpected end";
		NSString *reason = parser.parserError.userInfo[@"NSXMLParserErrorMessage"] ?: message;
		reason = [reason stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		return NppTreeError(@"XML", reason.length ? reason : @"unexpected end", (NSUInteger)MAX((NSInteger)1, parser.lineNumber), (NSUInteger)MAX((NSInteger)1, parser.columnNumber));
	}
	builder.root.pathName = nil;
	NSString *rootTag = nil;
	NSRegularExpression *tagName = NppTreeRegex(@"&lt;([^<\\s]+)</span>");
	NSTextCheckingResult *match = [tagName firstMatchInString:builder.root.labelHTML options:0 range:NSMakeRange(0, builder.root.labelHTML.length)];
	if (match) {
		rootTag = [builder.root.labelHTML substringWithRange:[match rangeAtIndex:1]];
		rootTag = [[rootTag stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"] stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
	}
	return NppTreeHTML(builder.root, rootTag ? [@"/" stringByAppendingString:rootTag] : @"");
}
