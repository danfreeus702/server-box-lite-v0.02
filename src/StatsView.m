#import "StatsView.h"

static NSColor *SBAccent(double frac) {
    // green -> amber -> red by usage fraction
    if (frac <= 0.60) return [NSColor colorWithCalibratedRed:0.22 green:0.72 blue:0.44 alpha:1];
    if (frac <= 0.85) return [NSColor colorWithCalibratedRed:0.95 green:0.65 blue:0.15 alpha:1];
    return [NSColor colorWithCalibratedRed:0.90 green:0.25 blue:0.22 alpha:1];
}

@implementation StatsView

- (instancetype)initWithFrame:(NSRect)f {
    if (self = [super initWithFrame:f]) { self.autoresizesSubviews = NO; }
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)reload { [self setNeedsDisplay:YES]; }

- (void)drawRect:(NSRect)dirty {
    [NSColor.controlBackgroundColor setFill];
    NSRectFill(dirty);

    CGFloat pad = 28, w = self.bounds.size.width - pad * 2;
    if (w < 80) return;
    CGFloat y = pad;

    NSDictionary *h1 = @{NSFontAttributeName: [NSFont systemFontOfSize:21 weight:NSFontWeightBold],
                         NSForegroundColorAttributeName: NSColor.labelColor};
    NSDictionary *h2 = @{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightRegular],
                         NSForegroundColorAttributeName: NSColor.secondaryLabelColor};
    NSDictionary *h3 = @{NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold],
                         NSForegroundColorAttributeName: NSColor.labelColor};
    NSDictionary *val = @{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular],
                          NSForegroundColorAttributeName: NSColor.labelColor};
    NSDictionary *sub = @{NSFontAttributeName: [NSFont systemFontOfSize:12],
                          NSForegroundColorAttributeName: NSColor.secondaryLabelColor};

    if (!self.server) {
        [@"No server selected" drawAtPoint:NSMakePoint(pad, y + 8) withAttributes:h1];
        [@"Add a server with the + button in the sidebar." drawAtPoint:NSMakePoint(pad, y + 40) withAttributes:sub];
        return;
    }

    // Title
    [[NSString stringWithFormat:@"%@", self.server.name] drawAtPoint:NSMakePoint(pad, y) withAttributes:h1];
    y += 30;
    NSString *protocol = [self.server.protocol uppercaseString] ?: @"SSH";
    NSString *conn = [protocol isEqualToString:@"SSH"]
        ? [NSString stringWithFormat:@"%@@%@:%ld",
           self.server.user.length ? self.server.user : @"root", self.server.host, (long)self.server.port]
        : [NSString stringWithFormat:@"%@ · %@:%ld", protocol, self.server.host, (long)self.server.port];
    [conn drawAtPoint:NSMakePoint(pad, y) withAttributes:h2];
    y += 34;

    // Status line
    if (self.stats && self.stats.online) {
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(pad, y + 3, 9, 9)];
        [NSColor.systemGreenColor setFill]; [dot fill];
        static NSDateFormatter *df;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ df = [[NSDateFormatter alloc] init]; df.dateFormat = @"HH:mm:ss"; });
        NSString *s = [NSString stringWithFormat:@"Online · updated %@",
                       [df stringFromDate:[NSDate date]]];
        [s drawAtPoint:NSMakePoint(pad + 16, y) withAttributes:sub];
    } else if (self.probing) {
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(pad, y + 3, 9, 9)];
        [NSColor.systemYellowColor setFill]; [dot fill];
        [@"Probing…" drawAtPoint:NSMakePoint(pad + 16, y) withAttributes:sub];
    } else {
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(pad, y + 3, 9, 9)];
        [NSColor.systemRedColor setFill]; [dot fill];
        NSString *s = self.stats.err.length ? self.stats.err : @"Offline";
        [s drawAtPoint:NSMakePoint(pad + 16, y) withAttributes:
         @{NSFontAttributeName: [NSFont systemFontOfSize:12],
           NSForegroundColorAttributeName: NSColor.systemRedColor}];
    }
    y += 34;

    ServerStats *st = (self.stats && self.stats.online) ? self.stats : nil;
    if (![protocol isEqualToString:@"SSH"]) {
        NSString *message = st
            ? [NSString stringWithFormat:@"%@ service responded on port %ld. Use Connect to open your remote client.",
               protocol, (long)self.server.port]
            : [NSString stringWithFormat:@"Check the host and port, and make sure the %@ service is running.",
               protocol];
        [message drawAtPoint:NSMakePoint(pad, y + 6) withAttributes:sub];
        return;
    }
    if (!st) {
        if (self.stats.err.length && !self.probing) {
            [@"Verify the host, port, user and credentials (double-click to edit)."
             drawAtPoint:NSMakePoint(pad, y + 6) withAttributes:sub];
        }
        return;
    }

    [@"Network throughput" drawAtPoint:NSMakePoint(pad, y) withAttributes:h3];
    NSString *networkSummary = st.networkRateAvailable
        ? [NSString stringWithFormat:@"RX %@/s  ·  TX %@/s  ·  all non-loopback interfaces",
           SBFormatBytes(st.networkRxBytesPerSecond),
           SBFormatBytes(st.networkTxBytesPerSecond)]
        : @"Unavailable on this host";
    [networkSummary drawAtPoint:NSMakePoint(pad, y + 20) withAttributes:sub];
    y += 48;

    CGFloat barW = w - 300;
    if (barW < 140) barW = w * 0.55;

    // --- CPU ---
    [@"CPU" drawAtPoint:NSMakePoint(pad, y) withAttributes:h3];
    NSString *cpuStr = [NSString stringWithFormat:@"%.0f%%", MIN(st.cpuPercent, 999)];
    CGSize cs = [cpuStr sizeWithAttributes:val];
    [cpuStr drawAtPoint:NSMakePoint(pad + w - cs.width, y - 1) withAttributes:val];
    y = [self drawBarAtY:y + 22 width:barW x:pad frac:MIN(st.cpuPercent / 100.0, 1.0)];
    NSString *load = [NSString stringWithFormat:@"load %.2f · %.2f · %.2f%@",
                      st.load1, st.load5, st.load15,
                      st.cores > 0 ? [NSString stringWithFormat:@"  ·  %ld cores", (long)st.cores] : @""];
    [load drawAtPoint:NSMakePoint(pad, y) withAttributes:sub];
    y += 34;

    // --- Memory ---
    if (st.memTotal > 0) {
        [@"Memory" drawAtPoint:NSMakePoint(pad, y) withAttributes:h3];
        NSString *ms = [NSString stringWithFormat:@"%@ / %@",
                        SBFormatBytes(st.memUsed), SBFormatBytes(st.memTotal)];
        cs = [ms sizeWithAttributes:val];
        [ms drawAtPoint:NSMakePoint(pad + w - cs.width, y - 1) withAttributes:val];
        y = [self drawBarAtY:y + 22 width:barW x:pad
                          frac:MIN((double)st.memUsed / (double)st.memTotal, 1.0)];
        y += 12;
    }

    // --- Swap ---
    if (st.swapTotal > 0) {
        [@"Swap" drawAtPoint:NSMakePoint(pad, y) withAttributes:h3];
        NSString *ss = [NSString stringWithFormat:@"%@ / %@",
                        SBFormatBytes(st.swapUsed), SBFormatBytes(st.swapTotal)];
        cs = [ss sizeWithAttributes:val];
        [ss drawAtPoint:NSMakePoint(pad + w - cs.width, y - 1) withAttributes:val];
        y = [self drawBarAtY:y + 22 width:barW x:pad
                          frac:MIN((double)st.swapUsed / (double)st.swapTotal, 1.0)];
        y += 12;
    }

    // --- Disks ---
    for (NSDictionary *d in st.disks) {
        unsigned long long total = [d[@"total"] unsignedLongLongValue];
        unsigned long long used  = [d[@"used"] unsignedLongLongValue];
        if (!total) continue;
        NSString *mount = d[@"mount"];
        [mount drawAtPoint:NSMakePoint(pad, y) withAttributes:h3];
        NSString *ds = [NSString stringWithFormat:@"%@ / %@ (%.0f%%)",
                        SBFormatBytes(used), SBFormatBytes(total), 100.0 * used / total];
        cs = [ds sizeWithAttributes:val];
        [ds drawAtPoint:NSMakePoint(pad + w - cs.width, y - 1) withAttributes:val];
        y = [self drawBarAtY:y + 22 width:barW x:pad frac:MIN((double)used / (double)total, 1.0)];
        y += 12;
    }

    // --- Footer info ---
    y += 6;
    if (st.osLabel.length) {
        [[NSString stringWithFormat:@"OS  %@", st.osLabel] drawAtPoint:NSMakePoint(pad, y) withAttributes:sub];
        y += 20;
    }
    if (st.uptimeLabel.length) {
        [[NSString stringWithFormat:@"Up  %@", st.uptimeLabel] drawAtPoint:NSMakePoint(pad, y) withAttributes:sub];
        y += 20;
    }
    if (st.hostLabel.length) {
        [[NSString stringWithFormat:@"Host  %@", st.hostLabel] drawAtPoint:NSMakePoint(pad, y) withAttributes:sub];
    }
}

- (CGFloat)drawBarAtY:(CGFloat)y width:(CGFloat)w x:(CGFloat)x frac:(double)frac {
    CGFloat h = 9;
    NSRect track = NSMakeRect(x, y, w, h);
    NSBezierPath *tp = [NSBezierPath bezierPathWithRoundedRect:track xRadius:h/2 yRadius:h/2];
    [NSColor.separatorColor setFill]; [tp fill];
    if (frac > 0.005) {
        NSRect fill = NSMakeRect(x, y, MAX(w * frac, h), h);
        NSBezierPath *fp = [NSBezierPath bezierPathWithRoundedRect:fill xRadius:h/2 yRadius:h/2];
        [SBAccent(frac) setFill]; [fp fill];
    }
    return y + h + 8;
}

@end
