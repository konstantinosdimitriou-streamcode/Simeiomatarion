#pragma once

#import <Foundation/Foundation.h>

// YES when the document should be rendered as Markdown.
BOOL NppPreviewIsMarkdown(NSString *language, NSString *lexer);

// What the preview pane can show for a document.
typedef NS_ENUM(NSInteger, NppPreviewKind) {
	NppPreviewKindNone = 0,
	NppPreviewKindMarkdown,
	NppPreviewKindHTML,
	NppPreviewKindSVG,
	NppPreviewKindCSV,
	NppPreviewKindTSV,
	NppPreviewKindJSON,
	NppPreviewKindYAML,
	NppPreviewKindTOML,
	NppPreviewKindXML,
};

// The preview kind from the document's language, lexer and file name.
NppPreviewKind NppPreviewKindFor(NSString *language, NSString *lexer, NSString *path);

// A short stable name for a kind ("markdown", "csv", …), used for settings.
NSString *NppPreviewKindName(NppPreviewKind kind);

// The <body> contents and the complete page for a document of a given kind.
// Tables (CSV/TSV) and Markdown blocks carry data-line="<0-based source line>".
NSString *NppPreviewBody(NSString *text, NppPreviewKind kind);
NSString *NppPreviewPage(NSString *text, NppPreviewKind kind, BOOL dark);
// The same page, following the system's light or dark appearance by itself
// (for Quick Look, which renders it outside the app).
NSString *NppPreviewAdaptivePage(NSString *text, NppPreviewKind kind);

// The narrowest folder WebKit may read for a page written to pageFile whose
// pictures and links resolve against base (the document's folder, or nil):
// the deepest folder holding both, or the page's own folder without a base.
// The temporary folder with symbolic links resolved (/var → /private/var). Pages
// must be written here: WebKit compares the page's path with the folder it may
// read as text, so a /var page under /private access is refused after the first load.
NSURL *NppPreviewTemporaryFolder(void);
NSURL *NppPreviewReadAccessURL(NSURL *pageFile, NSURL *base);

// Delimited text (CSV or TSV) to an HTML table. A CSV's separator (comma,
// semicolon or tab) is detected from its first line.
NSString *NppDelimitedHTML(NSString *text, BOOL tabSeparated);

// JSON to a collapsible tree that keeps the source's key order, or an error
// message naming the line and column.
NSString *NppJSONHTML(NSString *json);

// YAML, TOML and XML as the same kind of tree (StructuredPreview.mm).
NSString *NppYAMLHTML(NSString *yaml);
NSString *NppTOMLHTML(NSString *toml);
NSString *NppXMLHTML(NSString *xml);

// Markdown (CommonMark core plus the GitHub extensions people expect: tables,
// task lists, strikethrough, autolinks, alerts) to an HTML fragment. Every
// block carries data-line="<0-based source line>" so the preview can follow
// the editor's scroll position.
NSString *NppMarkdownHTML(NSString *markdown);

// Colours fenced code blocks: given the code and the fence's language tag,
// returns escaped HTML, or nil to show the code plain. Set once by the app.
typedef NSString *(^NppCodeHighlightBlock)(NSString *code, NSString *tag);
void NppSetCodeHighlighter(NppCodeHighlightBlock highlighter);

// The <body> contents for a document: rendered Markdown, the HTML itself for
// HTML documents, or escaped text in <pre> for anything else.
NSString *NppPreviewBodyHTML(NSString *text, NSString *language, NSString *lexer);

// A complete page, styled for the light or dark appearance.
NSString *NppPreviewHTML(NSString *text, NSString *language, NSString *lexer, BOOL dark);

// Remote content in previews. Markdown and HTML documents can refer to images,
// styles, fonts and media on the internet. By default the preview and the PDF
// export block every http(s) load; the user can allow them in Preferences or the
// View menu. The setting lives in the user defaults and is off unless turned on.
BOOL NppPreviewLoadsRemoteContent(void);
void NppPreviewSetLoadsRemoteContent(BOOL on);

// WebKit content rule list (JSON) that blocks every http and https load.
NSString *NppPreviewRemoteBlockRulesJSON(void);
