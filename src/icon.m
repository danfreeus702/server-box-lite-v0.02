#import <Cocoa/Cocoa.h>

static NSBezierPath *SBPath(NSRect rect, CGFloat radius) {
    return [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        const CGFloat size = 1024;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:size pixelsHigh:size bitsPerSample:8
            samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
            bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];

        NSRect bounds = NSMakeRect(0, 0, size, size);
        [SBPath(bounds, 190) addClip];
        NSGradient *background = [[NSGradient alloc]
            initWithStartingColor:[NSColor colorWithCalibratedRed:0.12 green:0.78 blue:0.75 alpha:1]
            endingColor:[NSColor colorWithCalibratedRed:0.18 green:0.32 blue:0.84 alpha:1]];
        [background drawInRect:bounds angle:45];

        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [NSColor colorWithCalibratedWhite:0 alpha:0.28];
        shadow.shadowBlurRadius = 42;
        shadow.shadowOffset = NSMakeSize(0, -22);
        [shadow set];

        NSRect chassis = NSMakeRect(218, 112, 588, 800);
        NSBezierPath *outer = SBPath(chassis, 74);
        [[NSColor colorWithCalibratedRed:0.055 green:0.09 blue:0.20 alpha:1] setFill];
        [outer fill];
        [NSGraphicsContext restoreGraphicsState];

        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [SBPath(chassis, 74) addClip];
        NSGradient *panel = [[NSGradient alloc]
            initWithStartingColor:[NSColor colorWithCalibratedRed:0.12 green:0.18 blue:0.32 alpha:1]
            endingColor:[NSColor colorWithCalibratedRed:0.055 green:0.09 blue:0.20 alpha:1]];
        [panel drawInRect:chassis angle:90];

        NSBezierPath *top = [NSBezierPath bezierPath];
        [top moveToPoint:NSMakePoint(282, 810)];
        [top lineToPoint:NSMakePoint(742, 810)];
        [[NSColor colorWithCalibratedWhite:1 alpha:0.14] setStroke];
        top.lineWidth = 5;
        [top stroke];

        for (NSInteger i = 0; i < 3; i++) {
            CGFloat y = 618 - i * 224;
            NSRect bay = NSMakeRect(270, y, 484, 164);
            NSBezierPath *slot = SBPath(bay, 34);
            [[NSColor colorWithCalibratedRed:0.20 green:0.27 blue:0.43 alpha:1] setFill];
            [slot fill];
            [[NSColor colorWithCalibratedWhite:1 alpha:0.12] setStroke];
            slot.lineWidth = 4;
            [slot stroke];

            NSBezierPath *led = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(310, y + 60, 42, 42)];
            [[NSColor colorWithCalibratedRed:0.24 green:0.91 blue:0.64 alpha:1] setFill];
            [led fill];

            NSBezierPath *activity = [NSBezierPath bezierPath];
            [activity moveToPoint:NSMakePoint(402, y + 103)];
            [activity lineToPoint:NSMakePoint(680, y + 103)];
            [[NSColor colorWithCalibratedRed:0.49 green:0.78 blue:0.96 alpha:0.9] setStroke];
            activity.lineWidth = 11;
            activity.lineCapStyle = NSLineCapStyleRound;
            [activity stroke];

            NSBezierPath *secondary = [NSBezierPath bezierPath];
            [secondary moveToPoint:NSMakePoint(402, y + 61)];
            [secondary lineToPoint:NSMakePoint(594, y + 61)];
            [[NSColor colorWithCalibratedWhite:1 alpha:0.32] setStroke];
            secondary.lineWidth = 8;
            secondary.lineCapStyle = NSLineCapStyleRound;
            [secondary stroke];
        }

        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSString *path = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"AppIcon_1024.png";
        [png writeToFile:path atomically:YES];
        NSLog(@"icon written");
    }
    return 0;
}
