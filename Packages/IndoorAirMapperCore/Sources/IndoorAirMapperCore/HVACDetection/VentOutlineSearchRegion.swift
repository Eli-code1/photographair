import CoreGraphics

/// Task 142: the part of the camera picture the visit camera's one-tap search reads (`VisionVentOutlineFinder`), cut out
/// as a picture of its own. Until this task the search set Vision's `regionOfInterest` and mapped the corners back from
/// the region, but Vision (measured on macOS on the Mac Studio) already reports them in the whole
/// picture, so the outline and its measured size shrank toward the middle to about 45 percent. A cut picture has no such
/// question: whatever Vision reads is the cut, and the corners are put back into the whole picture here.
///
/// Every rect and point is in Vision's way: normalized, origin at the bottom left. Core Image's pixel rects have their
/// origin at the bottom left too, so the pixel rect is the one to crop a `CIImage` of the picture with.
public enum VentOutlineSearchRegion {
    /// The region `fraction` of each side around the middle of the picture.
    public static func centered(fraction: CGFloat) -> CGRect {
        let side = min(max(fraction, 0), 1)
        return CGRect(x: (1 - side) / 2, y: (1 - side) / 2, width: side, height: side)
    }

    /// The whole pixels of `region` in a picture of this size, origin at the bottom left. Nil when nothing is left.
    public static func pixelRect(of region: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect? {
        guard imageWidth > 0, imageHeight > 0, region.minX.isFinite, region.minY.isFinite, region.width.isFinite, region.height.isFinite
        else { return nil }
        let width = CGFloat(imageWidth), height = CGFloat(imageHeight)
        // Each edge to its nearest whole pixel, so 0.275 of 1920 is 528 whatever the rounding of 0.275.
        let minX = (region.minX * width).rounded(), maxX = (region.maxX * width).rounded()
        let minY = (region.minY * height).rounded(), maxY = (region.maxY * height).rounded()
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        return rect
    }

    /// The part of the whole picture a cut of `pixelRect` really covers, normalized: whole pixels, so it can differ a
    /// little from the region asked for.
    public static func covered(by pixelRect: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect {
        let width = CGFloat(imageWidth), height = CGFloat(imageHeight)
        return CGRect(x: pixelRect.minX / width, y: pixelRect.minY / height, width: pixelRect.width / width, height: pixelRect.height / height)
    }

    /// A point Vision reported in the cut, in the whole picture.
    public static func wholePicturePoint(_ point: CGPoint, cutCovering covered: CGRect) -> CGPoint {
        CGPoint(x: covered.minX + point.x * covered.width, y: covered.minY + point.y * covered.height)
    }
}
