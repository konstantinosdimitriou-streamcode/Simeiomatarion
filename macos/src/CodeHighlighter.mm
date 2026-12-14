#import "CodeHighlighter.h"

#import "DocumentTab.h"
#import "LangCatalog.h"
#import "Scintilla.h"

namespace {

struct NppRunStyle {
	int light;
	int dark;
	bool bold;
	bool italic;
};

NSString *NppHex(int bgr) {
	return [NSString stringWithFormat:@"#%02x%02x%02x", bgr & 0xff, (bgr >> 8) & 0xff, (bgr >> 16) & 0xff];
}

void NppAppendEscaped(NSMutableString *out, const char *bytes, NSUInteger length) {
	NSString *text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding] ?: @"";
	text = [text stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
	text = [text stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
	text = [text stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
	[out appendString:text];
}

} // namespace

@implementation NppCodeHighlighter {
	LangCatalog *_catalog;
	DocumentTab *_scratch;
	NSCache<NSString *, NSString *> *_cache;
	NSMutableDictionary<NSString *, NSData *> *_palettes;
}

- (instancetype)initWithCatalog:(LangCatalog *)catalog {
	if ((self = [super init])) {
		_catalog = catalog;
		_cache = [NSCache new];
		_cache.countLimit = 400;
		_palettes = [NSMutableDictionary dictionary];
	}
	return self;
}

- (DocumentTab *)scratch {
	if (!_scratch) {
		_scratch = [[DocumentTab alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
		[_scratch.editor message:SCI_SETUNDOCOLLECTION wParam:0 lParam:0];
	}
	return _scratch;
}

- (NSString *)languageForTag:(NSString *)tag {
	NSString *key = [[tag stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lowercaseString];
	if ([key hasPrefix:@"{."]) {
		key = [key substringFromIndex:2];
	}
	key = [key stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"{}."]];
	if (!key.length || [key isEqualToString:@"text"] || [key isEqualToString:@"plain"] || [key isEqualToString:@"txt"]) {
		return nil;
	}
	static NSDictionary<NSString *, NSString *> *extensions;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		extensions = @{
			@"js": @"js", @"javascript": @"js", @"jsx": @"jsx", @"mjs": @"js", @"node": @"js",
			@"ts": @"ts", @"typescript": @"ts", @"tsx": @"ts",
			@"py": @"py", @"python": @"py", @"python3": @"py",
			@"sh": @"sh", @"bash": @"sh", @"zsh": @"sh", @"shell": @"sh", @"console": @"sh", @"shellsession": @"sh",
			@"c": @"c", @"h": @"h", @"cpp": @"cpp", @"c++": @"cpp", @"cc": @"cpp", @"cxx": @"cpp", @"hpp": @"hpp",
			@"cs": @"cs", @"csharp": @"cs", @"c#": @"cs",
			@"objc": @"m", @"objectivec": @"m", @"objective-c": @"m", @"objc++": @"mm", @"objective-c++": @"mm",
			@"swift": @"swift", @"go": @"go", @"golang": @"go", @"rust": @"rs", @"rs": @"rs",
			@"rb": @"rb", @"ruby": @"rb", @"java": @"java", @"kotlin": @"kt", @"kt": @"kt", @"scala": @"scala",
			@"php": @"php", @"html": @"html", @"htm": @"html", @"xhtml": @"xhtml", @"xml": @"xml", @"svg": @"svg", @"plist": @"plist",
			@"css": @"css", @"scss": @"scss", @"less": @"less", @"sql": @"sql", @"mysql": @"sql", @"postgresql": @"sql",
			@"yaml": @"yml", @"yml": @"yml", @"json": @"json", @"jsonc": @"json", @"json5": @"json5", @"toml": @"toml",
			@"ini": @"ini", @"cfg": @"cfg", @"md": @"md", @"markdown": @"md", @"lua": @"lua", @"perl": @"pl", @"pl": @"pl",
			@"r": @"r", @"powershell": @"ps1", @"ps1": @"ps1", @"pwsh": @"ps1", @"bat": @"bat", @"batch": @"bat", @"cmd": @"cmd",
			@"diff": @"diff", @"patch": @"patch", @"makefile": @"mak", @"make": @"mak", @"cmake": @"cmake",
			@"dockerfile": @"dockerfile", @"tex": @"tex", @"latex": @"tex", @"vb": @"vb", @"vbnet": @"vb",
			@"pascal": @"pas", @"delphi": @"pas", @"fortran": @"f90", @"haskell": @"hs", @"hs": @"hs",
			@"erlang": @"erl", @"nim": @"nim", @"d": @"d", @"asm": @"asm", @"nasm": @"asm", @"verilog": @"v", @"vhdl": @"vhd",
			@"tcl": @"tcl", @"coffee": @"coffee", @"coffeescript": @"coffee", @"groovy": @"groovy", @"gradle": @"gradle",
			@"julia": @"jl", @"raku": @"raku", @"sas": @"sas", @"matlab": @"m",
		};
	});
	LangInfo *info = nil;
	NSString *extension = extensions[key];
	if (extension) {
		info = [_catalog languageForPath:[@"code." stringByAppendingString:extension]];
	}
	if (!info) {
		info = [_catalog languageNamed:key];
	}
	if (!info && !extension && [key rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet].invertedSet].location == NSNotFound) {
		info = [_catalog languageForPath:[@"code." stringByAppendingString:key]];
	}
	if (!info || [info.name isEqualToString:@"normal"] || !info.lexer.length || [info.lexer isEqualToString:@"null"]) {
		return nil;
	}
	return info.name;
}

// Foreground, bold and italic of every style, for the light and the dark theme.
- (const NppRunStyle *)paletteForLanguage:(LangInfo *)info {
	NSData *data = _palettes[info.name];
	if (!data) {
		NSMutableData *table = [NSMutableData dataWithLength:sizeof(NppRunStyle) * 256];
		NppRunStyle *styles = (NppRunStyle *)table.mutableBytes;
		ScintillaView *editor = self.scratch.editor;
		[self.scratch applyLanguage:info dark:YES];
		for (int i = 0; i < 256; i++) {
			styles[i].dark = (int)[editor message:SCI_STYLEGETFORE wParam:(uptr_t)i lParam:0];
		}
		[self.scratch applyLanguage:info dark:NO];
		for (int i = 0; i < 256; i++) {
			styles[i].light = (int)[editor message:SCI_STYLEGETFORE wParam:(uptr_t)i lParam:0];
			styles[i].bold = [editor message:SCI_STYLEGETBOLD wParam:(uptr_t)i lParam:0] != 0;
			styles[i].italic = [editor message:SCI_STYLEGETITALIC wParam:(uptr_t)i lParam:0] != 0;
		}
		data = table;
		_palettes[info.name] = data;
	}
	return (const NppRunStyle *)data.bytes;
}

- (NSString *)htmlForCode:(NSString *)code tag:(NSString *)tag {
	NSString *name = [self languageForTag:tag];
	if (!name || code.length > 200000) {
		return nil;
	}
	NSString *key = [NSString stringWithFormat:@"%@\n%@", name, code];
	NSString *cached = [_cache objectForKey:key];
	if (cached) {
		return cached;
	}
	LangInfo *info = [_catalog languageNamed:name];
	if (!info) {
		return nil;
	}
	const NppRunStyle *styles = [self paletteForLanguage:info];
	ScintillaView *editor = self.scratch.editor;
	if (![self.scratch.language isEqualToString:info.name]) {
		[self.scratch applyLanguage:info dark:NO];
	}
	[self.scratch setUtf8Text:code];
	[editor message:SCI_COLOURISE wParam:0 lParam:-1];

	NSData *utf8 = [code dataUsingEncoding:NSUTF8StringEncoding];
	const char *bytes = (const char *)utf8.bytes;
	NSUInteger length = utf8.length;
	const NppRunStyle base = styles[STYLE_DEFAULT];
	NSMutableString *out = [NSMutableString stringWithCapacity:length * 2];
	NSUInteger start = 0;
	while (start < length) {
		int style = (int)[editor message:SCI_GETSTYLEAT wParam:start lParam:0] & 0xff;
		NSUInteger end = start + 1;
		while (end < length && ((int)[editor message:SCI_GETSTYLEAT wParam:end lParam:0] & 0xff) == style) {
			end++;
		}
		const NppRunStyle &run = styles[style];
		BOOL plain = run.light == base.light && run.dark == base.dark && !run.bold && !run.italic;
		if (!plain) {
			[out appendFormat:@"<span class=\"hl%@%@\" style=\"--l:%@;--d:%@\">", run.bold ? @" hb" : @"", run.italic ? @" hi" : @"", NppHex(run.light), NppHex(run.dark)];
		}
		NppAppendEscaped(out, bytes + start, end - start);
		if (!plain) {
			[out appendString:@"</span>"];
		}
		start = end;
	}
	[self.scratch setUtf8Text:@""];
	[_cache setObject:out forKey:key];
	return out;
}

@end
