// Rétrova — manuels PDF d'ES-DE lus par le moteur PDF d'Apple (CoreGraphics) au lieu de Poppler (GPL).
// Même interface et même format de sortie que es-pdf-converter/src/ConvertPDF.cpp d'ES-DE.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include "ConvertPDF.h"
#include <cmath>
#include <string>

static CGPDFDocumentRef openDocument(const std::string& path)
{
    NSURL* url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path.c_str()]];
    return CGPDFDocumentCreateWithURL((__bridge CFURLRef)url);
}

static std::string orientationOf(CGPDFPageRef page)
{
    switch (((CGPDFPageGetRotationAngle(page) % 360) + 360) % 360) {
        case 90: return "landscape";
        case 180: return "upside_down";
        case 270: return "seascape";
        default: return "portrait";
    }
}

int ConvertPDF::processFile(const std::string path, const std::string mode, int pageNum, int width,
                            int height, std::string& result)
{
    CGPDFDocumentRef document = openDocument(path);
    if (document == nullptr)
        return -1;
    const int pageCount = static_cast<int>(CGPDFDocumentGetNumberOfPages(document));

    if (mode == "-fileinfo") {
        for (int i = 1; i <= pageCount; ++i) {
            CGPDFPageRef page = CGPDFDocumentGetPage(document, i);
            if (page == nullptr) {
                CGPDFDocumentRelease(document);
                return -1;
            }
            const CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
            result.append(std::to_string(i)).append(";").append(orientationOf(page)).append(";")
                .append(std::to_string(box.size.width)).append(";")
                .append(std::to_string(box.size.height)).append("\n");
        }
        CGPDFDocumentRelease(document);
        return 0;
    }

    if (pageNum < 1 || pageNum > pageCount || width <= 0 || height <= 0) {
        CGPDFDocumentRelease(document);
        return -1;
    }
    CGPDFPageRef page = CGPDFDocumentGetPage(document, pageNum);
    const CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);

    // Pixels ARGB32 comme Poppler : octets B, G, R, A, première ligne = haut de la page.
    const size_t stride = static_cast<size_t>(width) * 4;
    result.assign(stride * static_cast<size_t>(height), '\0');
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(result.data(), width, height, 8, stride, space,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (context == nullptr) {
        CGPDFDocumentRelease(document);
        result.clear();
        return -1;
    }
    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
    CGContextFillRect(context, CGRectMake(0, 0, width, height));
    const CGFloat scale = std::fmin(width / box.size.width, height / box.size.height);
    CGContextTranslateCTM(context, 0, height - box.size.height * scale);
    CGContextScaleCTM(context, scale, scale);
    CGContextTranslateCTM(context, -box.origin.x, -box.origin.y);
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextDrawPDFPage(context, page);
    CGContextRelease(context);
    CGPDFDocumentRelease(document);
    return 0;
}
