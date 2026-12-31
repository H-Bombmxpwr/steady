import XCTest
@testable import _5

@MainActor
final class PhotoCropTests: XCTestCase {
    /// 400 × 200: red on the left half, blue on the right.
    private var photo: UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format).image {
            UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            UIColor.blue.setFill(); $0.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        }
    }

    private func redness(_ data: Data?, x: Int) throws -> Bool {
        let image = try XCTUnwrap(UIImage(data: XCTUnwrap(data))?.cgImage)
        let dot = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: image.height / 2, width: 1, height: 1)))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[0] > pixel[2]
    }

    private func scroller() -> CropScrollView {
        let view = CropScrollView(image: photo)
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        view.layoutIfNeeded()
        return view
    }

    private func check(_ crop: CGRect, _ x: CGFloat, _ y: CGFloat, _ side: CGFloat, line: UInt = #line) {
        XCTAssertEqual(crop.minX, x, accuracy: 1, line: line); XCTAssertEqual(crop.minY, y, accuracy: 1, line: line)
        XCTAssertEqual(crop.width, side, accuracy: 1, line: line); XCTAssertEqual(crop.height, side, accuracy: 1, line: line)
    }

    func testItStartsInTheMiddleAndFollowsTheDrag() {
        let view = scroller()
        check(view.crop, 100, 0, 200)
        view.contentOffset.x = -view.contentInset.left
        check(view.crop, 0, 0, 200)
        // Pulled past the edge, it's still only photo.
        view.contentOffset.x = -view.contentInset.left - 80
        check(view.crop, 0, 0, 200)
        view.zoomScale = view.minimumZoomScale * 2
        view.contentOffset = CGPoint(x: 300 * view.zoomScale - view.contentInset.left, y: 100 * view.zoomScale - view.contentInset.top)
        check(view.crop, 300, 100, 100)
    }

    func testTurningThePhoneKeepsTheCrop() {
        let view = scroller()
        view.zoomScale = view.minimumZoomScale * 2
        view.contentOffset = CGPoint(x: 250 * view.zoomScale - view.contentInset.left, y: 50 * view.zoomScale - view.contentInset.top)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 340)
        view.layoutIfNeeded()
        check(view.crop, 250, 50, 100)
    }

    func testOnlyWhatWasInTheCircleIsKept() async throws {
        let left = PhotoCrop.square(photo, CGRect(x: 0, y: 0, width: 200, height: 200))
        let middle = PhotoCrop.square(photo, CGRect(x: 100, y: 0, width: 200, height: 200))
        XCTAssertTrue(try redness(left, x: 500))
        XCTAssertTrue(try redness(middle, x: 20))
        XCTAssertFalse(try redness(middle, x: 490))
        XCTAssertEqual(SocialService.avatarJPEG(try XCTUnwrap(left)).flatMap(UIImage.init)?.size, CGSize(width: 256, height: 256))
        let loaded = await PhotoCrop.load(try XCTUnwrap(photo.pngData()))
        XCTAssertEqual(loaded?.size, CGSize(width: 400, height: 200))
        let junk = await PhotoCrop.load(Data("not a photo".utf8))
        XCTAssertNil(junk)
    }
}
