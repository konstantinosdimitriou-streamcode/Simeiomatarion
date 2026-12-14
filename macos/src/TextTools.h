#pragma once

#import <Foundation/Foundation.h>

NSString *NppFormatByteCount(unsigned long long bytes, NSString *unit);
NSString *NppPrettyJSON(NSString *text, NSString **error);
NSString *NppPrettyXML(NSString *text, NSString **error);

// Reformats a Markdown (GFM) table so its pipes line up: lines[0] is the header
// row and lines[1] the delimiter row. Keeps each column's alignment. Returns
// nil when the lines are not a table.
NSArray<NSString *> *NppFormatMarkdownTable(NSArray<NSString *> *lines);
