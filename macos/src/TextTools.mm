#import "TextTools.h"

NSString *NppFormatByteCount(unsigned long long bytes, NSString *unit) {
	NSString *mode = unit.lowercaseString ?: @"auto";
	BOOL forceMB = [mode isEqualToString:@"mb"];
	BOOL forceKB = [mode isEqualToString:@"kb"];
	if (forceMB || (!forceKB && bytes >= 1024ull * 1024ull)) {
		double mb = bytes / 1048576.0;
		if (mb < 10.0) {
			return [NSString stringWithFormat:@"%.2f MB", mb];
		}
		if (mb < 100.0) {
			return [NSString stringWithFormat:@"%.1f MB", mb];
		}
		return [NSString stringWithFormat:@"%.0f MB", mb];
	}
	double kb = bytes / 1024.0;
	if (kb < 10.0) {
		return [NSString stringWithFormat:@"%.1f KB", kb];
	}
	return [NSString stringWithFormat:@"%.0f KB", kb];
}

NSString *NppPrettyJSON(NSString *text, NSString **error) {
	NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
	if (!data) {
		if (error) {
			*error = @"Invalid JSON.";
		}
		return nil;
	}
	NSError *parseError = nil;
	id object = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:&parseError];
	if (!object) {
		if (error) {
			*error = parseError.localizedDescription ?: @"Invalid JSON.";
		}
		return nil;
	}
	NSData *pretty = [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingPrettyPrinted error:&parseError];
	if (!pretty) {
		if (error) {
			*error = parseError.localizedDescription ?: @"Invalid JSON.";
		}
		return nil;
	}
	NSString *result = [[NSString alloc] initWithData:pretty encoding:NSUTF8StringEncoding];
	if (result.length && ![result hasSuffix:@"\n"]) {
		result = [result stringByAppendingString:@"\n"];
	}
	return result;
}

NSString *NppPrettyXML(NSString *text, NSString **error) {
	NSError *parseError = nil;
	NSXMLDocument *document = [[NSXMLDocument alloc] initWithXMLString:text ?: @"" options:NSXMLNodePreserveWhitespace error:&parseError];
	if (!document) {
		if (error) {
			*error = parseError.localizedDescription ?: @"Invalid XML.";
		}
		return nil;
	}
	document.characterEncoding = @"UTF-8";
	NSString *pretty = [document XMLStringWithOptions:NSXMLNodePrettyPrint];
	if (pretty.length && ![pretty hasSuffix:@"\n"]) {
		pretty = [pretty stringByAppendingString:@"\n"];
	}
	return pretty;
}

#pragma mark - Markdown tables

static NSArray<NSString *> *NppTableCells(NSString *line) {
	NSString *row = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
	NSMutableArray<NSString *> *cells = [NSMutableArray array];
	NSMutableString *cell = [NSMutableString string];
	BOOL code = NO;
	NSUInteger length = row.length;
	for (NSUInteger index = 0; index < length; index++) {
		unichar c = [row characterAtIndex:index];
		if (c == '\\' && index + 1 < length) {
			[cell appendFormat:@"%C%C", c, [row characterAtIndex:index + 1]];
			index++;
			continue;
		}
		if (c == '`') {
			code = !code;
		}
		if (c == '|' && !code) {
			[cells addObject:[cell stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
			[cell setString:@""];
			continue;
		}
		[cell appendFormat:@"%C", c];
	}
	[cells addObject:[cell stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
	if ([row hasPrefix:@"|"] && cells.count > 1) {
		[cells removeObjectAtIndex:0];
	}
	if ([row hasSuffix:@"|"] && ![row hasSuffix:@"\\|"] && cells.count > 1) {
		[cells removeLastObject];
	}
	return cells;
}

static NSUInteger NppDisplayWidth(NSString *text) {
	__block NSUInteger width = 0;
	[text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *character, NSRange range, NSRange enclosing, BOOL *stop) {
		(void)range; (void)enclosing; (void)stop;
		UTF32Char scalar = 0;
		[character getBytes:&scalar maxLength:4 usedLength:NULL encoding:NSUTF32LittleEndianStringEncoding options:0 range:NSMakeRange(0, character.length) remainingRange:NULL];
		// East Asian wide characters and emoji take two columns in a monospaced font.
		BOOL wide = (scalar >= 0x1100 && scalar <= 0x115F) || (scalar >= 0x2E80 && scalar <= 0xA4CF) || (scalar >= 0xAC00 && scalar <= 0xD7A3) || (scalar >= 0xF900 && scalar <= 0xFAFF) || (scalar >= 0xFE30 && scalar <= 0xFE4F) || (scalar >= 0xFF00 && scalar <= 0xFF60) || (scalar >= 0xFFE0 && scalar <= 0xFFE6) || (scalar >= 0x1F300 && scalar <= 0x1FAFF) || (scalar >= 0x20000 && scalar <= 0x3FFFD);
		width += wide ? 2 : 1;
	}];
	return width;
}

static NSString *NppRepeat(NSString *text, NSUInteger count) {
	return [@"" stringByPaddingToLength:count * text.length withString:text startingAtIndex:0];
}

NSArray<NSString *> *NppFormatMarkdownTable(NSArray<NSString *> *lines) {
	if (lines.count < 2) {
		return nil;
	}
	NSRegularExpression *delimiter = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\|?\\s*:?-+:?\\s*(\\|\\s*:?-+:?\\s*)*\\|?\\s*$" options:0 error:nil];
	if (![delimiter firstMatchInString:lines[1] options:0 range:NSMakeRange(0, lines[1].length)] || [lines[0] rangeOfString:@"|"].location == NSNotFound) {
		return nil;
	}
	NSString *indent = @"";
	NSRange firstText = [lines[0] rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet.invertedSet];
	if (firstText.location != NSNotFound && firstText.location < 4) {
		indent = [lines[0] substringToIndex:firstText.location];
	}
	NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
	for (NSString *line in lines) {
		[rows addObject:NppTableCells(line)];
	}
	NSUInteger columns = 0;
	for (NSArray *row in rows) {
		columns = MAX(columns, row.count);
	}
	// 0 none, 1 left, 2 center, 3 right
	NSMutableArray<NSNumber *> *alignment = [NSMutableArray array];
	NSMutableArray<NSNumber *> *widths = [NSMutableArray array];
	for (NSUInteger column = 0; column < columns; column++) {
		NSString *marker = column < rows[1].count ? rows[1][column] : @"---";
		BOOL left = [marker hasPrefix:@":"];
		BOOL right = [marker hasSuffix:@":"];
		[alignment addObject:@(left && right ? 2 : right ? 3 : left ? 1 : 0)];
		NSUInteger width = 3;
		for (NSUInteger index = 0; index < rows.count; index++) {
			if (index != 1 && column < rows[index].count) {
				width = MAX(width, NppDisplayWidth(rows[index][column]));
			}
		}
		[widths addObject:@(width)];
	}
	NSMutableArray<NSString *> *output = [NSMutableArray array];
	for (NSUInteger index = 0; index < rows.count; index++) {
		NSMutableArray<NSString *> *cells = [NSMutableArray array];
		for (NSUInteger column = 0; column < columns; column++) {
			NSUInteger width = widths[column].unsignedIntegerValue;
			NSInteger align = alignment[column].integerValue;
			if (index == 1) {
				NSString *dashes = NppRepeat(@"-", width - (align == 2 ? 2 : align ? 1 : 0));
				[cells addObject:align == 2 ? [NSString stringWithFormat:@":%@:", dashes] : align == 1 ? [@":" stringByAppendingString:dashes] : align == 3 ? [dashes stringByAppendingString:@":"] : dashes];
				continue;
			}
			NSString *text = column < rows[index].count ? rows[index][column] : @"";
			NSUInteger pad = width - MIN(width, NppDisplayWidth(text));
			NSUInteger before = align == 3 ? pad : align == 2 ? pad / 2 : 0;
			[cells addObject:[NSString stringWithFormat:@"%@%@%@", NppRepeat(@" ", before), text, NppRepeat(@" ", pad - before)]];
		}
		[output addObject:[NSString stringWithFormat:@"%@| %@ |", indent, [cells componentsJoinedByString:@" | "]]];
	}
	return output;
}
