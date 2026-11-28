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
        shadow.shadowBlurRadius = 30;
        shadow.shadowOffset = NSMakeSize(0, -14);
        [shadow set];

        for (NSInteger i = 0; i < 3; i++) {
            CGFloat y = 180 + i * 225;
            NSRect chassis = NSMakeRect(192, y, 640, 205);
            NSBezierPath *body = SBPath(chassis, 42);
            NSGradient *metal = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithCalibratedRed:0.91 green:0.93 blue:0.96 alpha:1]
                endingColor:[NSColor colorWithCalibratedRed:0.55 green:0.61 blue:0.68 alpha:1]];
            [metal drawInBezierPath:body angle:90];
            [[NSColor colorWithCalibratedWhite:1 alpha:0.62] setStroke];
            body.lineWidth = 4;
            [body stroke];

            NSRect face = NSMakeRect(197, y + 4, 630, 55);
            NSBezierPath *front = SBPath(face, 28);
            NSGradient *frontMetal = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithCalibratedRed:0.58 green:0.64 blue:0.71 alpha:1]
                endingColor:[NSColor colorWithCalibratedRed:0.37 green:0.43 blue:0.51 alpha:1]];
            [frontMetal drawInBezierPath:front angle:90];

            for (NSInteger port = 0; port < 2; port++) {
                NSRect portRect = NSMakeRect(264 + port * 66, y + 22, 38, 17);
                NSBezierPath *usbPort = SBPath(portRect, 6);
                [[NSColor colorWithCalibratedRed:0.16 green:0.20 blue:0.25 alpha:1] setFill];
                [usbPort fill];
                [[NSColor colorWithCalibratedWhite:1 alpha:0.32] setStroke];
                usbPort.lineWidth = 2;
                [usbPort stroke];
            }

            NSBezierPath *audioPort = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(410, y + 21, 19, 19)];
            [[NSColor colorWithCalibratedRed:0.16 green:0.20 blue:0.25 alpha:1] setFill];
            [audioPort fill];

            NSBezierPath *indicator = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(758, y + 23, 14, 14)];
            [[NSColor colorWithCalibratedRed:0.20 green:0.86 blue:0.70 alpha:1] setFill];
            [indicator fill];

            NSBezierPath *topHighlight = [NSBezierPath bezierPath];
            [topHighlight moveToPoint:NSMakePoint(244, y + 179)];
            [topHighlight lineToPoint:NSMakePoint(780, y + 179)];
            [[NSColor colorWithCalibratedWhite:1 alpha:0.52] setStroke];
            topHighlight.lineWidth = 4;
            [topHighlight stroke];

            [NSGraphicsContext saveGraphicsState];
            NSAffineTransform *mirror = [NSAffineTransform transform];
            NSAffineTransformStruct mirrorMatrix = { -1, 0, 0, 1, 1024, 0 };
            [mirror setTransformStruct:mirrorMatrix];
            [mirror concat];

            NSBezierPath *leaf = [NSBezierPath bezierPath];
            [leaf moveToPoint:NSMakePoint(512, y + 145)];
            [leaf curveToPoint:NSMakePoint(535, y + 91)
                controlPoint1:NSMakePoint(553, y + 139)
                controlPoint2:NSMakePoint(546, y + 108)];
            [leaf curveToPoint:NSMakePoint(478, y + 112)
                controlPoint1:NSMakePoint(514, y + 62)
                controlPoint2:NSMakePoint(478, y + 78)];
            [leaf curveToPoint:NSMakePoint(512, y + 145)
                controlPoint1:NSMakePoint(469, y + 137)
                controlPoint2:NSMakePoint(489, y + 149)];
            [[NSColor colorWithCalibratedRed:0.20 green:0.55 blue:0.49 alpha:1] setFill];
            [leaf fill];

            NSBezierPath *vein = [NSBezierPath bezierPath];
            [vein moveToPoint:NSMakePoint(490, y + 105)];
            [vein lineToPoint:NSMakePoint(522, y + 128)];
            [[NSColor colorWithCalibratedRed:0.82 green:0.91 blue:0.86 alpha:0.85] setStroke];
            vein.lineWidth = 3;
            [vein stroke];
            [NSGraphicsContext restoreGraphicsState];
        }

        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSString *path = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"AppIcon_1024.png";
        [png writeToFile:path atomically:YES];
        NSLog(@"icon written");
    }
    return 0;
}
