#import "MinimapView.h"

#import <objc/message.h>

@implementation NppMinimapView {
	NSArray<NSString *> *_cachedLines;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
	self = [super initWithFrame:frameRect];
	if (self) {
		self.wantsLayer = YES;
		_viewportScale = 0.2;
	}
	return self;
}

// Height of one line in the map: fixed for short files, so a 15-line file is a
// small block at the top instead of 15 bars stretched over the whole height.
static const CGFloat kMinimapRow = 3.0;

- (NSUInteger)rowCount {
	if (self.text.length) {
		return MAX((NSUInteger)1, [self textLines].count);
	}
	return self.lineWidths.count;
}

- (void)setText:(NSString *)text {
	if (text == _text || [text isEqualToString:_text]) {
		return;
	}
	_text = [text copy];
	_cachedLines = nil;
	[self setNeedsDisplay:YES];
}

- (NSArray<NSString *> *)textLines {
	if (!_cachedLines) {
		NSString *text = self.text ?: @"";
		// enumerateLines treats CRLF as one break, so line counts match the editor.
		NSMutableArray<NSString *> *lines = [NSMutableArray array];
		[text enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
			(void)stop;
			[lines addObject:line];
		}];
		if ([text hasSuffix:@"\n"] || [text hasSuffix:@"\r"]) {
			[lines addObject:@""];
		}
		_cachedLines = lines;
	}
	return _cachedLines;
}

- (CGFloat)rowHeight {
	NSUInteger count = [self rowCount];
	if (count == 0) {
		return kMinimapRow;
	}
	return MIN(kMinimapRow, self.bounds.size.height / count);
}

// The part of the view the file takes up, from the top.
- (CGFloat)contentHeight {
	return MIN(self.bounds.size.height, [self rowHeight] * [self rowCount]);
}

// Fraction of the file under a point, measured on the drawn content, not the whole view.
- (CGFloat)fractionAtPoint:(NSPoint)point {
	CGFloat fromTop = self.bounds.size.height - point.y;
	return MIN(1, MAX(0, fromTop / MAX(1, [self contentHeight])));
}

- (void)drawRect:(NSRect)dirtyRect {
	(void)dirtyRect;
	NSRect bounds = self.bounds;
	[NSColor.textBackgroundColor setFill];
	NSRectFill(bounds);
	[NSColor.separatorColor setFill];
	NSRectFill(NSMakeRect(0, 0, 1, bounds.size.height));
	CGFloat top = bounds.size.height;
	CGFloat row = [self rowHeight];
	CGFloat content = [self contentHeight];
	if (self.text.length && row >= 1.5) {
		// Real text in a tiny monospaced font, like a zoomed-out page.
		NSArray<NSString *> *lines = [self textLines];
		NSFont *font = [NSFont fontWithName:@"Menlo" size:row * 0.95] ?: [NSFont monospacedSystemFontOfSize:row * 0.95 weight:NSFontWeightRegular];
		NSDictionary *attributes = @{NSFontAttributeName: font, NSForegroundColorAttributeName: [NSColor.labelColor colorWithAlphaComponent:0.55]};
		CGFloat y = top;
		for (NSString *line in lines) {
			y -= row;
			if (y + row < NSMinY(dirtyRect)) {
				break;
			}
			if (line.length == 0) {
				continue;
			}
			NSString *shown = line.length > 160 ? [line substringToIndex:160] : line;
			shown = [shown stringByReplacingOccurrencesOfString:@"\t" withString:@"    "];
			[shown drawAtPoint:NSMakePoint(6, y) withAttributes:attributes];
		}
	} else {
		// Long files: one bar per line, as wide as the line.
		NSArray<NSNumber *> *widths = self.lineWidths;
		if (widths.count == 0 && self.text.length) {
			NSMutableArray<NSNumber *> *measured = [NSMutableArray array];
			for (NSString *line in [self textLines]) {
				[measured addObject:@(line.length)];
			}
			widths = measured;
		}
		row = widths.count ? MIN(kMinimapRow, bounds.size.height / widths.count) : row;
		content = MIN(bounds.size.height, row * widths.count);
		CGFloat y = top;
		[[NSColor.labelColor colorWithAlphaComponent:0.28] setFill];
		for (NSNumber *length in widths) {
			y -= row;
			CGFloat bar = MIN(bounds.size.width - 12, MAX(2, length.doubleValue * 0.6));
			NSRectFill(NSMakeRect(6, y, bar, MAX(0.5, row * 0.7)));
		}
	}
	if (content <= 0) {
		return;
	}
	// The part of the file the editor shows now.
	CGFloat height = MAX(row * 2, content * MIN(1, MAX(0, self.viewportScale)));
	CGFloat originFromTop = content * MIN(1, MAX(0, self.viewportStart));
	originFromTop = MAX(0, MIN(content - height, originFromTop));
	NSRect viewport = NSMakeRect(1, top - originFromTop - height, bounds.size.width - 1, height);
	[[NSColor.controlAccentColor colorWithAlphaComponent:0.12] setFill];
	NSRectFillUsingOperation(viewport, NSCompositingOperationSourceOver);
	[[NSColor.controlAccentColor colorWithAlphaComponent:0.35] setFill];
	NSRectFillUsingOperation(NSMakeRect(1, NSMinY(viewport), bounds.size.width - 1, 1), NSCompositingOperationSourceOver);
	NSRectFillUsingOperation(NSMakeRect(1, NSMaxY(viewport) - 1, bounds.size.width - 1, 1), NSCompositingOperationSourceOver);
	if (self.hovering) {
		CGFloat mark = top - content * MIN(1, MAX(0, self.hoverFraction));
		[[NSColor.controlAccentColor colorWithAlphaComponent:0.95] setFill];
		NSRectFill(NSMakeRect(1, mark - 1, bounds.size.width - 1, 2));
	}
}

- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	for (NSTrackingArea *area in self.trackingAreas) {
		[self removeTrackingArea:area];
	}
	NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:(NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect) owner:self userInfo:nil];
	[self addTrackingArea:area];
}

- (void)reportHover:(NSEvent *)event inside:(BOOL)inside {
	if (inside) {
		NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
		self.hoverFraction = [self fractionAtPoint:point];
		self.hovering = YES;
	} else {
		self.hovering = NO;
	}
	[self setNeedsDisplay:YES];
	if (self.target && self.hoverAction) {
		((void (*)(id, SEL, id))objc_msgSend)(self.target, self.hoverAction, self);
	}
}

- (void)mouseEntered:(NSEvent *)event {
	[self reportHover:event inside:YES];
}

- (void)mouseMoved:(NSEvent *)event {
	[self reportHover:event inside:YES];
}

- (void)mouseExited:(NSEvent *)event {
	[self reportHover:event inside:NO];
}

- (void)mouseDown:(NSEvent *)event {
	NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
	self.clickedFraction = [self fractionAtPoint:point];
	if (self.target && self.action) {
		((void (*)(id, SEL, id))objc_msgSend)(self.target, self.action, self);
	}
}

@end

@implementation NppMinimapZoom

- (BOOL)isFlipped {
	return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
	(void)event;
	return YES;
}

- (BOOL)isOpaque {
	return YES;
}

- (NSRect)rectForRow:(NSInteger)index {
	return NSMakeRect(4, 8 + index * 17, MAX(8, self.bounds.size.width - 8), 17);
}

- (NSInteger)rowIndexAtPoint:(NSPoint)point {
	NSInteger count = (NSInteger)self.rowNumbers.count;
	if (count <= 0) {
		return 0;
	}
	for (NSInteger index = 0; index < count; index++) {
		if (NSPointInRect(point, [self rectForRow:index])) {
			return index;
		}
	}
	NSInteger guess = (NSInteger)floor((point.y - 8) / 17);
	return MIN(count - 1, MAX(0, guess));
}

- (void)updateTrackingAreas {
	[super updateTrackingAreas];
	for (NSTrackingArea *area in self.trackingAreas) {
		[self removeTrackingArea:area];
	}
	NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:(NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect) owner:self userInfo:nil];
	[self addTrackingArea:area];
}

- (NSColor *)cardColor {
	NSColor *color = [NSColor.textBackgroundColor colorUsingType:NSColorTypeComponentBased];
	return color ?: [NSColor colorWithCalibratedWhite:1 alpha:1];
}

- (void)drawRect:(NSRect)dirtyRect {
	(void)dirtyRect;
	NSColor *background = [self cardColor];
	self.layer.backgroundColor = background.CGColor;
	self.layer.opaque = YES;
	[background setFill];
	NSRectFillUsingOperation(self.bounds, NSCompositingOperationCopy);
	NSRect card = NSInsetRect(self.bounds, 0.5, 0.5);
	NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:card xRadius:6 yRadius:6];
	[background setFill];
	[path fill];
	[NSColor.separatorColor setStroke];
	[path stroke];
	NSFont *font = [NSFont fontWithName:@"Menlo" size:12] ?: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
	NSFont *numberFont = [NSFont fontWithName:@"Menlo" size:11] ?: font;
	NSArray<NSString *> *rows = self.rows ?: @[];
	NSArray<NSNumber *> *numbers = self.rowNumbers ?: @[];
	for (NSUInteger index = 0; index < rows.count; index++) {
		long number = index < numbers.count ? numbers[index].longValue : 0;
		NSRect row = [self rectForRow:(NSInteger)index];
		if (number == self.focusLine) {
			[[NSColor.controlAccentColor colorWithAlphaComponent:0.35] setFill];
			NSRectFill(row);
		}
		NSString *label = [NSString stringWithFormat:@"%ld", number];
		NSDictionary *numberAttributes = @{
			NSFontAttributeName: numberFont,
			NSForegroundColorAttributeName: number == self.focusLine ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
			NSParagraphStyleAttributeName: [self numberStyle]
		};
		NSDictionary *textAttributes = @{
			NSFontAttributeName: font,
			NSForegroundColorAttributeName: NSColor.labelColor,
			NSParagraphStyleAttributeName: [self clipStyle]
		};
		[label drawWithRect:NSMakeRect(8, row.origin.y, 46, row.size.height) options:NSStringDrawingUsesLineFragmentOrigin attributes:numberAttributes];
		[rows[index] drawWithRect:NSMakeRect(58, row.origin.y, MAX(8, row.size.width - 62), row.size.height) options:NSStringDrawingUsesLineFragmentOrigin attributes:textAttributes];
	}
}

- (NSParagraphStyle *)numberStyle {
	NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
	style.alignment = NSTextAlignmentRight;
	style.lineBreakMode = NSLineBreakByClipping;
	return style;
}

- (NSParagraphStyle *)clipStyle {
	NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
	style.lineBreakMode = NSLineBreakByClipping;
	return style;
}

- (void)mouseMoved:(NSEvent *)event {
	if (self.rowNumbers.count == 0) {
		return;
	}
	NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
	NSInteger index = [self rowIndexAtPoint:point];
	long line = self.rowNumbers[index].longValue;
	if (line != self.focusLine) {
		self.focusLine = line;
		[self setNeedsDisplay:YES];
	}
}

- (BOOL)clickAtViewPoint:(NSPoint)point {
	NSArray<NSNumber *> *numbers = self.rowNumbers ?: @[];
	if (numbers.count == 0) {
		return NO;
	}
	NSInteger index = [self rowIndexAtPoint:point];
	self.focusLine = numbers[index].longValue;
	self.clickedLine = self.focusLine - 1;
	NSFont *font = [NSFont fontWithName:@"Menlo" size:12] ?: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
	CGFloat charWidth = MAX(1, [@"0" sizeWithAttributes:@{NSFontAttributeName: font}].width);
	if (point.x <= 58) {
		self.clickedColumn = 0;
	} else {
		self.clickedColumn = (long)floor(((point.x - 58) + charWidth * 0.5) / charWidth);
	}
	[self setNeedsDisplay:YES];
	if (self.target && self.action) {
		((void (*)(id, SEL, id))objc_msgSend)(self.target, self.action, self);
	}
	return YES;
}

- (void)mouseDown:(NSEvent *)event {
	NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
	[self clickAtViewPoint:point];
}

- (void)mouseUp:(NSEvent *)event {
	(void)event;
	if (self.clickedLine < 0 || !(self.target && self.action)) {
		return;
	}
	((void (*)(id, SEL, id))objc_msgSend)(self.target, self.action, self);
}

- (void)mouseExited:(NSEvent *)event {
	(void)event;
	if (self.target && self.exitAction) {
		((void (*)(id, SEL, id))objc_msgSend)(self.target, self.exitAction, self);
	}
}

@end
