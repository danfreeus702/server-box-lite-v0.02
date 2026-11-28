#import "VTScreen.h"

// 16-color palette tuned for a dark background
static NSColor *SBPalette(NSUInteger i) {
    static NSColor *p[16];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        p[0]  = [NSColor colorWithCalibratedRed:0.12 green:0.12 blue:0.14 alpha:1];
        p[1]  = [NSColor colorWithCalibratedRed:0.90 green:0.35 blue:0.34 alpha:1];
        p[2]  = [NSColor colorWithCalibratedRed:0.42 green:0.80 blue:0.44 alpha:1];
        p[3]  = [NSColor colorWithCalibratedRed:0.93 green:0.76 blue:0.35 alpha:1];
        p[4]  = [NSColor colorWithCalibratedRed:0.45 green:0.63 blue:0.92 alpha:1];
        p[5]  = [NSColor colorWithCalibratedRed:0.75 green:0.52 blue:0.90 alpha:1];
        p[6]  = [NSColor colorWithCalibratedRed:0.40 green:0.80 blue:0.80 alpha:1];
        p[7]  = [NSColor colorWithCalibratedRed:0.85 green:0.85 blue:0.87 alpha:1];
        p[8]  = [NSColor colorWithCalibratedRed:0.45 green:0.45 blue:0.48 alpha:1];
        p[9]  = [NSColor colorWithCalibratedRed:1.00 green:0.50 blue:0.48 alpha:1];
        p[10] = [NSColor colorWithCalibratedRed:0.55 green:0.92 blue:0.57 alpha:1];
        p[11] = [NSColor colorWithCalibratedRed:1.00 green:0.87 blue:0.50 alpha:1];
        p[12] = [NSColor colorWithCalibratedRed:0.60 green:0.75 blue:1.00 alpha:1];
        p[13] = [NSColor colorWithCalibratedRed:0.85 green:0.65 blue:1.00 alpha:1];
        p[14] = [NSColor colorWithCalibratedRed:0.55 green:0.92 blue:0.92 alpha:1];
        p[15] = [NSColor colorWithCalibratedRed:0.96 green:0.96 blue:0.97 alpha:1];
    });
    return p[i & 15];
}

typedef NS_ENUM(NSInteger, SBTermState) {
    SBTermNormal = 0,
    SBTermEsc,
    SBTermCSI,
    SBTermOSC,
};

@interface VTScreen ()
{
    NSMutableArray<NSMutableAttributedString *> *_lines;
    NSInteger _col;
    SBTermState _state;
    NSMutableString *_csiParams;
    NSMutableData *_pendingUTF8;
    NSColor *_fg;
    BOOL _bold;
    NSInteger _maxHistory;
}
@end

@implementation VTScreen

- (instancetype)initWithCols:(NSInteger)cols rows:(NSInteger)rows {
    if (self = [super init]) {
        _cols = MAX(cols, 20);
        _rows = MAX(rows, 5);
        _lines = [NSMutableArray array];
        _state = SBTermNormal;
        _csiParams = [NSMutableString string];
        _pendingUTF8 = [NSMutableData data];
        _fg = SBPalette(7);
        _bold = NO;
        _maxHistory = 800;
        [self newLineAtEnd];
    }
    return self;
}

- (void)clear {
    [_lines removeAllObjects];
    [self newLineAtEnd];
    _col = 0;
}

#pragma mark - line helpers

- (NSDictionary *)attrs {
    if (_bold) {
        return @{NSForegroundColorAttributeName: _fg,
                 NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12.5 weight:NSFontWeightBold]};
    }
    return @{NSForegroundColorAttributeName: _fg,
             NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12.5 weight:NSFontWeightRegular]};
}

- (NSMutableAttributedString *)newLineAtEnd {
    NSMutableAttributedString *l = [[NSMutableAttributedString alloc] initWithString:@"" attributes:[self attrs]];
    [_lines addObject:l];
    if ((NSInteger)_lines.count > _maxHistory) {
        [_lines removeObjectAtIndex:0];
    }
    return l;
}

- (NSMutableAttributedString *)currentLine {
    if (_lines.count == 0) return [self newLineAtEnd];
    return _lines.lastObject;
}

#pragma mark - char placement

- (void)putChar:(unichar)c {
    if (c == '\n') {
        [self newLineAtEnd];
        _col = 0;
        return;
    }
    if (c == '\r') { _col = 0; return; }
    if (c == '\b') { if (_col > 0) _col--; return; }
    if (c == '\t') {
        NSInteger next = ((_col / 8) + 1) * 8;
        while (_col < next) { [self putChar:' ']; }
        return;
    }
    if (c < 32) return; // BEL, SO, SI etc. ignored

    NSMutableAttributedString *line = [self currentLine];
    NSString *ch = [NSString stringWithFormat:@"%C", c];
    if (_col >= _cols) {                    // wrap
        [self newLineAtEnd];
        _col = 0;
        line = [self currentLine];
    }
    NSRange r = NSMakeRange(_col, 1);
    if (_col < (NSInteger)line.length) {
        [line replaceCharactersInRange:r withString:ch];
        [line setAttributes:[self attrs] range:r];
    } else {
        // pad with spaces up to col
        if (_col > (NSInteger)line.length) {
            NSMutableString *pad = [NSMutableString string];
            while ((NSInteger)pad.length < _col - (NSInteger)line.length) [pad appendString:@" "];
            [line appendAttributedString:
             [[NSAttributedString alloc] initWithString:pad attributes:[self attrs]]];
        }
        [line appendAttributedString:[[NSAttributedString alloc] initWithString:ch attributes:[self attrs]]];
    }
    _col++;
}

#pragma mark - SGR

- (void)applySGR:(NSString *)params {
    if (params.length == 0) { _fg = SBPalette(7); _bold = NO; return; }
    for (NSString *ps in [params componentsSeparatedByString:@";"]) {
        NSInteger p = ps.length ? ps.integerValue : 0;
        if (p == 0) { _fg = SBPalette(7); _bold = NO; }
        else if (p == 1) { _bold = YES; }
        else if (p == 22) { _bold = NO; }
        else if (p == 39) { _fg = SBPalette(7); }
        else if (p >= 30 && p <= 37) { _fg = SBPalette(p - 30); }
        else if (p >= 90 && p <= 97) { _fg = SBPalette(p - 90 + 8); }
        // backgrounds (40-47, 100-107) ignored for simplicity
    }
}

#pragma mark - CSI dispatch

- (void)dispatchCSI:(unichar)final params:(NSString *)params {
    NSArray<NSString *> *pp = [params componentsSeparatedByString:@";"];
    NSInteger p1 = pp.count > 0 && pp[0].length ? pp[0].integerValue : -1;
    NSInteger p2 = pp.count > 1 && pp[1].length ? pp[1].integerValue : -1;
    NSInteger n = MAX(p1, 1);
    NSInteger cursorRow = (NSInteger)_lines.count - 1;

    switch (final) {
        case 'A': { // up
            NSInteger target = MAX(cursorRow - n, 0);
            while (cursorRow > target) { [self newLineBefore:cursorRow]; cursorRow--; }
            break;
        }
        case 'B': { // down
            while (cursorRow < cursorRow + n && (NSInteger)_lines.count <= cursorRow + n) {
                [self newLineAtEnd];
                cursorRow = (NSInteger)_lines.count - 1;
            }
            break;
        }
        case 'C': _col = MIN(_col + n, _cols - 1); break;
        case 'D': _col = MAX(_col - n, 0); break;
        case 'G': case '`': _col = MAX(MIN((p1 > 0 ? p1 : 1) - 1, _cols - 1), 0); break;
        case 'H': case 'f': { // absolute position (1-based)
            NSInteger row = MAX((p1 > 0 ? p1 : 1) - 1, 0);
            NSInteger col = MAX((p2 > 0 ? p2 : 1) - 1, 0);
            while ((NSInteger)_lines.count <= row) [self newLineAtEnd];
            _col = MIN(col, _cols - 1);
            break;
        }
        case 'J': {
            NSInteger mode = (p1 < 0 ? 0 : p1);
            if (mode == 2 || mode == 3) {
                [_lines removeAllObjects];
                [self newLineAtEnd];
                _col = 0;
            } else if (mode == 0) {
                NSMutableAttributedString *cur = [self currentLine];
                if (_col < (NSInteger)cur.length) {
                    [cur deleteCharactersInRange:NSMakeRange(_col, cur.length - _col)];
                }
                cursorRow = (NSInteger)_lines.count - 1;
                while ((NSInteger)_lines.count > cursorRow + 1) [_lines removeLastObject];
            } else if (mode == 1) {
                for (NSInteger i = 0; i < cursorRow && i < (NSInteger)_lines.count; i++) {
                    [(NSMutableAttributedString *)_lines[i]
                        setAttributedString:[[NSMutableAttributedString alloc] initWithString:@""]];
                }
                NSMutableAttributedString *cur = [self currentLine];
                if (_col > 0 && _col <= (NSInteger)cur.length) {
                    [cur deleteCharactersInRange:NSMakeRange(0, _col)];
                    _col = 0;
                }
            }
            break;
        }
        case 'K': {
            NSMutableAttributedString *cur = [self currentLine];
            NSInteger mode = (p1 < 0 ? 0 : p1);
            if (mode == 0) {
                if (_col < (NSInteger)cur.length) {
                    [cur deleteCharactersInRange:NSMakeRange(_col, cur.length - _col)];
                }
            } else if (mode == 2) {
                [cur setAttributedString:[[NSMutableAttributedString alloc] initWithString:@""]];
            } else if (mode == 1) {
                if (_col > 0 && _col <= (NSInteger)cur.length) {
                    [cur deleteCharactersInRange:NSMakeRange(0, _col)];
                    _col = 0;
                }
            }
            break;
        }
        case 'm': [self applySGR:params]; break;
        default: break; // r, h, l, d, s, u, c … ignored
    }
}

- (void)newLineBefore:(NSInteger)idx {
    NSMutableAttributedString *l = [[NSMutableAttributedString alloc] initWithString:@""];
    idx = MAX(MIN(idx, (NSInteger)_lines.count), 0);
    [_lines insertObject:l atIndex:idx];
    if ((NSInteger)_lines.count > _maxHistory) [_lines removeObjectAtIndex:0];
}

#pragma mark - feed

- (void)feed:(NSData *)data {
    if (!data.length) return;
    [_pendingUTF8 appendData:data];

    // Decode complete UTF-8; stash trailing partial sequences for next round.
    NSData *decodable = [self completeUTF8Prefix:_pendingUTF8];
    NSUInteger consumed = decodable.length;
    NSString *s = [[NSString alloc] initWithData:decodable encoding:NSUTF8StringEncoding];
    if (!s) { [_pendingUTF8 setLength:0]; return; }
    NSRange rest = NSMakeRange(consumed, _pendingUTF8.length - consumed);
    NSData *tail = rest.length ? [_pendingUTF8 subdataWithRange:rest] : [NSData data];
    [_pendingUTF8 setLength:0];
    if (tail.length) [_pendingUTF8 appendData:tail];

    for (NSUInteger i = 0; i < s.length; i++) {
        [self feedChar:[s characterAtIndex:i]];
    }
}

// Returns the longest prefix that is valid UTF-8 (drops incomplete tails into _pendingUTF8 via caller)
- (NSData *)completeUTF8Prefix:(NSData *)d {
    const unsigned char *b = d.bytes;
    NSUInteger len = d.length, keep = len;
    // find start of last (possibly incomplete) sequence
    NSUInteger i = len >= 4 ? len - 4 : 0;
    for (; i < len; i++) {
        unsigned char c = b[i];
        if ((c & 0x80) == 0) continue;          // ascii
        NSUInteger seqLen = 0;
        if ((c & 0xE0) == 0xC0) seqLen = 2;
        else if ((c & 0xF0) == 0xE0) seqLen = 3;
        else if ((c & 0xF8) == 0xF0) seqLen = 4;
        else continue;                           // stray continuation byte
        if (i + seqLen > len) { keep = i; break; } // incomplete tail
        i += seqLen - 1;
    }
    return [d subdataWithRange:NSMakeRange(0, keep)];
}

- (void)feedChar:(unichar)c {
    switch (_state) {
        case SBTermNormal:
            if (c == 0x1B) { _state = SBTermEsc; }
            else [self putChar:c];
            break;
        case SBTermEsc:
            if (c == '[') { _state = SBTermCSI; [_csiParams setString:@""]; }
            else if (c == ']') { _state = SBTermOSC; }
            else { _state = SBTermNormal; } // ESC ( B etc. ignored
            break;
        case SBTermCSI:
            if (c >= '0' && c <= '9') { [_csiParams appendFormat:@"%C", c]; }
            else if (c == ';') { [_csiParams appendString:@";"]; }
            else if (c >= 0x40 && c <= 0x7E) {
                _state = SBTermNormal;
                [self dispatchCSI:c params:_csiParams];
            }
            // intermediate bytes 0x20–0x2F ignored
            break;
        case SBTermOSC:
            if (c == 0x07) { _state = SBTermNormal; }         // BEL terminator
            else if (c == 0x1B) { _state = SBTermNormal; }    // assume ESC\ (next \ ignored as stray)
            break;
    }
}

#pragma mark - output

- (NSInteger)cursorCol { return _col; }

- (NSInteger)cursorRowFromBottom {
    return 0; // cursor is always on the last line in this append-style model
}

- (NSAttributedString *)attributedString {
    NSInteger visible = _rows;
    NSInteger start = MAX((NSInteger)_lines.count - visible, 0);
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    NSDictionary *base = @{NSForegroundColorAttributeName: SBPalette(7),
                           NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12.5 weight:NSFontWeightRegular]};
    for (NSInteger i = start; i < (NSInteger)_lines.count; i++) {
        if (i > start) [out appendAttributedString:
                        [[NSAttributedString alloc] initWithString:@"\n" attributes:base]];
        NSMutableAttributedString *l = _lines[i];
        if (l.length == 0) continue;
        [out appendAttributedString:l];
    }
    return out;
}

@end
