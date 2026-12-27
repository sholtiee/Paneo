import XCTest
@testable import Paneo

final class WallpaperPanoramaTests: XCTestCase {
    let primary = WallpaperDisplay(id: "main", name: "Retina", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
    let portrait = WallpaperDisplay(id: "left", name: "Portrait", frame: CGRect(x: -1080, y: -320, width: 1080, height: 1920), scale: 1)

    func testRotatedLeftDisplayAndNegativeCoordinatesUseOneLogicalScene() {
        let plan = WallpaperGeometry(displays: [primary, portrait], mode: .panorama)
        XCTAssertEqual(plan.size, CGSize(width: 2520, height: 1920))
        XCTAssertEqual(plan.scale, 2)
        XCTAssertEqual(plan.viewport(for: portrait), CGRect(x: 0, y: 0, width: 1080, height: 1920))
        XCTAssertEqual(plan.viewport(for: primary), CGRect(x: 1080, y: 320, width: 1440, height: 900))
        XCTAssertEqual(plan.cursor(CGPoint(x: -1, y: 400)), CGPoint(x: 1079, y: 1200))
        XCTAssertEqual(plan.cursor(CGPoint(x: 0, y: 400)), CGPoint(x: 1080, y: 1200))
        XCTAssertNil(plan.cursor(CGPoint(x: 100, y: 1100)))
    }

    func testPanoramaSeamsAndRasterAreIndependentOfDisplayEnumerationOrder() {
        let first = WallpaperGeometry(displays: [primary, portrait], mode: .panorama)
        let second = WallpaperGeometry(displays: [portrait, primary], mode: .panorama)
        XCTAssertEqual(first.viewport(for: primary), second.viewport(for: primary))
        XCTAssertEqual(first.viewport(for: portrait).maxX, first.viewport(for: primary).minX)
        let raster = WallpaperRaster(settings: WallpaperSettings(), size: first.size, scale: first.scale)
        XCTAssertLessThanOrEqual(first.size.width * first.size.height * pow(raster.pixelScale, 2), 12_000_001)
    }

    func testMirroredPointerMatchesAspectFillAndIgnoresLetterbox() {
        let plan = WallpaperGeometry(displays: [primary, portrait], mode: .mirror)
        let center = CGPoint(x: portrait.frame.midX, y: portrait.frame.midY)
        XCTAssertEqual(plan.cursor(center), CGPoint(x: 720, y: 450))
        XCTAssertNil(plan.cursor(CGPoint(x: -540, y: 1500), fit: .fit))
        XCTAssertEqual(plan.cursor(CGPoint(x: -1080, y: 640), fit: .stretch), CGPoint(x: 0, y: 450))
    }

    func testCroppedEdgesRemainAnchoredAcrossTheWholePanorama() {
        let image = CGSize(width: 3840, height: 1080)
        let viewport = CGSize(width: 1920, height: 1080)
        XCTAssertEqual(WallpaperGeometry.placed(image, in: viewport, fit: .fill, position: .zero).minX, 0)
        XCTAssertEqual(WallpaperGeometry.placed(image, in: viewport, fit: .fill, position: CGPoint(x: 1,y: 0)).maxX, 1920)
        XCTAssertEqual(WallpaperGeometry.placed(image, in: viewport, fit: .fit, position: .zero).maxY, 1080)
        XCTAssertEqual(WallpaperGeometry.placed(image, in: viewport, fit: .fit, position: CGPoint(x: 0,y: 1)).minY, 0)
    }

    func testOneCoveredDisplayDoesNotFreezeTheOtherHalf() {
        var policy = WallpaperEnvironment()
        policy.covered = ["main"]
        XCTAssertNil(policy.pauseReason(WallpaperPolicy(), displays: [primary, portrait]))
        policy.covered.insert("left")
        XCTAssertNotNil(policy.pauseReason(WallpaperPolicy(), displays: [primary, portrait]))
    }
}
