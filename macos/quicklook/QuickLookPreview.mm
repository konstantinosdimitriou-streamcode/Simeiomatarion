// Quick Look preview extension: Space in Finder shows Markdown, CSV, TSV, JSON,
// YAML, TOML and XML files the way Simeiomatarion's preview pane does.

#import <Cocoa/Cocoa.h>
#import <Quartz/Quartz.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "Encoding.h"
#import "PreviewHTML.h"

// Past this, only the beginning of the file is shown.
NSString *NppQuickLookPage(NSURL *url, BOOL *isMarkdown, NSError **outError);

static const NSUInteger kNppQuickLookBytes = 4 * 1024 * 1024;

static NppPreviewKind NppQuickLookKind(NSURL *url, NSString *contentType) {
	NppPreviewKind kind = NppPreviewKindFor(nil, nil, url.path);
	if (kind != NppPreviewKindNone) {
		return kind;
	}
	UTType *type = contentType.length ? [UTType typeWithIdentifier:contentType] : nil;
	if ([type conformsToType:UTTypeJSON]) {
		return NppPreviewKindJSON;
	}
	if ([type conformsToType:UTTypeCommaSeparatedText]) {
		return NppPreviewKindCSV;
	}
	if ([type conformsToType:UTTypeTabSeparatedText]) {
		return NppPreviewKindTSV;
	}
	if ([type conformsToType:UTTypeYAML]) {
		return NppPreviewKindYAML;
	}
	if ([type conformsToType:UTTypeXML]) {
		return NppPreviewKindXML;
	}
	return NppPreviewKindMarkdown;
}

// The preview page for a file, or nil with an error when it cannot be read.
NSString *NppQuickLookPage(NSURL *url, BOOL *isMarkdown, NSError **outError) {
	NSError *error = nil;
	NSFileHandle *file = [NSFileHandle fileHandleForReadingFromURL:url error:&error];
	if (!file) {
		if (outError) {
			*outError = error;
		}
		return nil;
	}
	NSData *data = [file readDataUpToLength:kNppQuickLookBytes + 1 error:&error] ?: [NSData data];
	[file closeFile];
	BOOL cut = data.length > kNppQuickLookBytes;
	if (cut) {
		data = [data subdataWithRange:NSMakeRange(0, kNppQuickLookBytes)];
	}
	DecodedBuffer decoded = DecodeBuffer((const uint8_t *)data.bytes, data.length);
	NSString *text = [[NSString alloc] initWithBytes:decoded.utf8.data() length:decoded.utf8.size() encoding:NSUTF8StringEncoding];
	if (!text) {
		// A cut can split a character: drop the broken tail.
		NSData *utf8 = [NSData dataWithBytes:decoded.utf8.data() length:decoded.utf8.size()];
		for (NSUInteger trim = 1; !text && trim <= 3 && trim < utf8.length; trim++) {
			text = [[NSString alloc] initWithData:[utf8 subdataWithRange:NSMakeRange(0, utf8.length - trim)] encoding:NSUTF8StringEncoding];
		}
	}
	text = text ?: @"";
	if (cut) {
		// Keep whole lines only, so the last row or block is not half drawn.
		NSRange lastLine = [text rangeOfString:@"\n" options:NSBackwardsSearch];
		if (lastLine.location != NSNotFound) {
			text = [text substringToIndex:lastLine.location + 1];
		}
	}
	NSString *contentType = nil;
	[url getResourceValue:&contentType forKey:NSURLTypeIdentifierKey error:nil];
	NppPreviewKind kind = NppQuickLookKind(url, contentType);
	if (isMarkdown) {
		*isMarkdown = kind == NppPreviewKindMarkdown;
	}
	NSString *page = NppPreviewAdaptivePage(text, kind);
	if (cut) {
		NSString *note = [NSString stringWithFormat:@"<p class=\"note\">Showing the first %lu MB. Open the file in Simeiomatarion to see all of it.</p>", (unsigned long)(kNppQuickLookBytes / (1024 * 1024))];
		NSRange body = [page rangeOfString:@"</body>" options:NSBackwardsSearch];
		page = body.location == NSNotFound ? [page stringByAppendingString:note] : [page stringByReplacingCharactersInRange:NSMakeRange(body.location, 0) withString:note];
	}
	return page;
}

@interface NppQuickLookPreview : NSViewController <QLPreviewingController>
@end

@implementation NppQuickLookPreview

- (void)loadView {
	self.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
}

- (void)providePreviewForFileRequest:(QLFilePreviewRequest *)request completionHandler:(void (^)(QLPreviewReply *reply, NSError *error))handler {
	NSError *error = nil;
	BOOL markdown = NO;
	NSString *page = NppQuickLookPage(request.fileURL, &markdown, &error);
	if (!page) {
		handler(nil, error);
		return;
	}
	NSData *html = [page dataUsingEncoding:NSUTF8StringEncoding];
	QLPreviewReply *reply = [[QLPreviewReply alloc] initWithDataOfContentType:UTTypeHTML contentSize:CGSizeMake(markdown ? 860 : 1000, 1100) dataCreationBlock:^NSData *(QLPreviewReply *replyToUpdate, NSError **creationError) {
		(void)replyToUpdate;
		(void)creationError;
		return html;
	}];
	reply.stringEncoding = NSUTF8StringEncoding;
	reply.title = request.fileURL.lastPathComponent;
	handler(reply, nil);
}

@end
