// icon.m — renders AppIcon_1024.png programmatically (pure CoreGraphics)
#import <Cocoa/Cocoa.h>

int main(int argc, const char **argv) {
    @autoreleasepool {
        const CGFloat S = 1024;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:S pixelsHigh:S bitsPerSample:8
            samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
            bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];

        // rounded-square background with vertical gradient
        NSRect bg = NSMakeRect(0, 0, S, S);
        NSBezierPath *bpath = [NSBezierPath bezierPathWithRoundedRect:bg xRadius:180 yRadius:180];
        [bpath addClip];
        NSGradient *g = [[NSGradient alloc] initWithStartingColor:
            [NSColor colorWithCalibratedRed:0.13 green:0.19 blue:0.33 alpha:1]
            endingColor:[NSColor colorWithCalibratedRed:0.05 green:0.08 blue:0.15 alpha:1]];
        [g drawInRect:bg angle:90];

        // three server units
        for (int i = 0; i < 3; i++) {
            CGFloat y = 200 + i * 240;
            NSRect unit = NSMakeRect(200, y, 624, 180);
            NSBezierPath *u = [NSBezierPath bezierPathWithRoundedRect:unit xRadius:26 yRadius:26];
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.10] setFill];
            [u fill];
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.25] setStroke];
            u.lineWidth = 6;
            [u stroke];
            // LED dot
            NSColor *led = (i == 1) ? [NSColor colorWithCalibratedRed:1.0 green:0.75 blue:0.2 alpha:1]
                                    : [NSColor colorWithCalibratedRed:0.3 green:0.9 blue:0.5 alpha:1];
            NSBezierPath *d = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(256, y + 72, 44, 44)];
            [led setFill];
            [d fill];
            // slot lines
            for (int k = 0; k < 2; k++) {
                NSBezierPath *line = [NSBezierPath bezierPath];
                [line moveToPoint:NSMakePoint(340, y + 62 + k * 56)];
                [line lineToPoint:NSMakePoint(760, y + 62 + k * 56)];
                [[NSColor colorWithCalibratedWhite:1.0 alpha:0.35] setStroke];
                line.lineWidth = 10;
                line.lineCapStyle = NSLineCapStyleRound;
                [line stroke];
            }
        }

        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSString *outPath = (argc > 1) ? [NSString stringWithUTF8String:argv[1]] : @"AppIcon_1024.png";
        [png writeToFile:outPath atomically:YES];
        NSLog(@"icon written");
    }
    return 0;
}
