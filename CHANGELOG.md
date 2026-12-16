# Changelog

All notable changes to Simeiomatarion are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
The app version lives in [`VERSION`](VERSION) and the build number in [`BUILD_NUMBER`](BUILD_NUMBER).

## [Unreleased]

## [1.2.0] - 2026-12-15

### Added

- A modern window layout: one-row toolbar (New, Open, Save, Undo, Redo, a Search in files field and a Tools menu), flat tabs with file-type icons, a breadcrumb under the tabs, Find floating over the editor with a match count, and a text minimap that can be switched off.
- Folder sidebar: shows the full folder path and has a right-click menu (open, open to the side, new file or folder, find in folder, reveal, copy path, rename, duplicate, move to Trash).
- Status bar menus: Ln/Col opens Go to Line; encoding, line endings, language and indentation open their menus. Indentation (tabs or 2/3/4/8 spaces) is detected per file.
- Open Quickly searches every file under the sidebar folder with fuzzy matching, along with open tabs and recent files.
- A redesigned Find in Files panel with Aa / ab / .* toggles, Find All, Replace All and results that show the file, folder, line and highlighted match.
- A draggable divider between the editor and the preview (double-click for equal halves; View menu choices; remembered).
- Default App for File Types… chooses which kinds of text file open in Simeiomatarion.

### Changed

- Dropping a tab on another pane moves it there instead of swapping panes.
- The JSON preview shows the whole document, brackets and commas included.

### Fixed

- Greek text in Windows-1253 files opens as Greek instead of Windows-1252.
- The preview could stay blank or show the previous file after the first load.
- Open Quickly no longer opens the first match when you pause typing; Return or a double-click opens it.
- The line endings menu ticks the current line ending.
- The remaining menus, windows and prompts are translated into Greek.

## [1.1.0] - 2026-12-14

### Added

- View modes for Markdown, CSV, TSV, HTML, SVG and JSON files: Editor Only, Editor and Preview, or Preview Only, chosen from a switch at the right of the status bar or the View menu (Preview ⌥⌘P toggles the side preview, Preview Only ⌥⌘⇧P). Each format remembers its own choice: Markdown, TSV and SVG open beside a preview, CSV opens in its editable table, HTML and JSON open in the editor.
- The Markdown renderer covers headings, emphasis, strikethrough, nested and ordered lists, task lists, block quotes, GitHub alerts, tables, fenced and indented code, images, reference links, autolinks, front matter and raw HTML (scripts never run).
- CSV and TSV previews show a table with row numbers, a sticky header and right-aligned numbers (comma, semicolon or tab detected); JSON shows a collapsible tree in the file's key order, or the line and column of a syntax error; SVG shows the picture; HTML pages load their stylesheets and pictures from next to the file.
- The preview follows the editor's scroll position (Markdown, CSV, TSV), keeps its place while typing, opens web links in the browser and linked files in a new tab, and follows the light/dark theme.
- Markdown is a built-in language (`.md`, `.markdown`, …) with syntax colours in the editor.
- YAML, TOML and XML previews show a collapsible tree, or the line of a syntax error.
- Fenced code blocks in the Markdown preview are coloured with the editor's own lexers, in light and dark.
- Double-clicking a block, table row or tree node in the preview moves the editor to its source line; double-clicking a JSON, YAML, TOML or XML key copies its path.
- CSV and TSV tables sort by a click on a column header, filter rows as you type, and show Sum and Average rows for numeric columns.
- File > Export Preview as PDF… and Export Preview as HTML….
- Pasting a picture into a saved Markdown document saves it as a PNG in an `images` folder beside the document and inserts the link.
- Edit > Format Markdown Table lines up the table around the cursor and keeps column alignment.
- View > Command Palette… (⌘⇧A) finds and runs any menu command by name.
- Lines changed since the last git commit are marked in the gutter (green added, blue changed, red removed), updated as you type. View > Show Git Changes turns it off. Not in the App Store version.
- Each save over a file keeps the old contents as a version; File > Browse Versions… opens an earlier version in a new tab or compares it with the file.
- Files of 32 MB or more open without colouring, wrapping, preview, outline or change history, so they stay fast.
- The window remembers its frame for each arrangement of displays, and moves back there when a display is connected again.
- File > Share… shares the saved file or the text. System services work on the editor's selection, and Services > New Simeiomatarion Document with Selection opens text from any app.
- A Quick Look extension previews Markdown, CSV, TSV, JSON, YAML and TOML files in Finder (Space) the way the preview pane does, following the light/dark appearance.

### Fixed

- After minimizing, clicking the Dock icon no longer moves the window to another display.
- First launch without a saved session no longer stops part-way through start-up.
- When an open file is deleted on disk and the document has unsaved changes, the prompt offers Save As… so the changes are not lost.
- Recovery of unsaved buffers no longer stops when its saved data is damaged.

## [1.0.0] - 2026-10-28

First versioned release of Simeiomatarion, a native arm64 text and code editor for macOS.

### Added

- Native AppKit app using Scintilla 5.6.6, Lexilla 5.5.3 and Boost.Regex, statically linked into one arm64 executable.
- Tabs, opening files dropped onto the window or the Dock icon, and several files side by side in panes that keep their own tabs and sizes, with in-place compare.
- Syntax highlighting and folding for every Lexilla lexer, with keywords and styles from `langs.model.xml` and `stylers.model.xml`.
- Find, find previous, replace, replace all, regular expressions and Find in Files. The current match is highlighted and scrolled into view, and a document can be closed from its Find in Files row.
- Folder sidebar, outline, minimap, snippets, clipboard history, user languages, HTML preview and text tools.
- View-only Office views for PDF, DOC, DOCX and XLSX, and a table view for CSV.
- Encodings (UTF-8, UTF-8 BOM, UTF-16 LE/BE, Windows-1252) and CRLF/CR/LF detection and conversion.
- One recordable macro, configurable shortcuts, Preferences, session restore and recovery of unsaved buffers.
- Native dylib plugin ABI with bundled sample, MIME tools, converter and JSON tools plugins.
- Localization support and an app icon.
- `VERSION` and `BUILD_NUMBER` as the single source of truth for `CFBundleShortVersionString` and `CFBundleVersion`. The About box shows the version.
- GPL-3.0 `LICENSE`, `NOTICE` with third-party copyright notices (also in the app under About → Acknowledgements), and README screenshots.
- `scripts/fetch-upstream.sh` fetches and verifies the third-party source tree; the Makefile runs it when `upstream/` is missing.
- App Store metadata: bundle identifier `gr.streamcode.simeiomatarion`, category Developer Tools, copyright, export-compliance flag and a privacy manifest (`PrivacyInfo.xcprivacy`).

### Changed

- The app is named Simeiomatarion, with its own icon. The executable is `Simeiomatarion` and settings live in `~/Library/Application Support/Simeiomatarion` (copied once from the earlier folder).
- A prompt confirms before closing documents. Preferences can turn it off.

[Unreleased]: https://github.com/konstantinosdimitriou-streamcode/Simeiomatarion/compare/v1.0.0...dev
[1.0.0]: https://github.com/konstantinosdimitriou-streamcode/Simeiomatarion/releases/tag/v1.0.0
