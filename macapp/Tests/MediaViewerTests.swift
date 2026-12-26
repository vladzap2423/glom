import PingVela
import XCTest

@testable import PingVelaMac

final class MediaViewerTests: XCTestCase {
  func testPreviewOnlyForSmallNonTransientVideosWithKnownSize() throws {
    func shouldPreview(_ size: String, transient: Bool = false) throws -> Bool {
      let json = """
        {"index":0,"kind":"video","name":"clip.mp4","duration":12,"size":\(size),"transient":\(transient)}
        """
      let file = try JSONDecoder().decode(Attachment.self, from: Data(json.utf8))
      return MemoryVideo.shouldPreview(file)
    }
    XCTAssertTrue(try shouldPreview("5242880"))
    XCTAssertFalse(try shouldPreview("5242881"))
    XCTAssertFalse(try shouldPreview("null"))
    XCTAssertFalse(try shouldPreview("0"))
    XCTAssertFalse(try shouldPreview("120", transient: true))
  }

  func testPlayerByteRequestsClampToEndAndRejectInvalidOffsets() {
    XCTAssertEqual(MemoryVideo.range(offset: 2, length: 3, toEnd: false, count: 10), 2..<5)
    XCTAssertEqual(MemoryVideo.range(offset: 2, length: 3, toEnd: true, count: 10), 2..<10)
    XCTAssertEqual(MemoryVideo.range(offset: 8, length: .max, toEnd: false, count: 10), 8..<10)
    XCTAssertNil(MemoryVideo.range(offset: -1, length: 1, toEnd: false, count: 10))
    XCTAssertNil(MemoryVideo.range(offset: 11, length: 1, toEnd: true, count: 10))
  }

  func testPanStaysInsidePhotoAndResetRecenters() {
    let image = CGSize(width: 400, height: 200)
    let viewport = CGSize(width: 400, height: 500)
    let zoom = PhotoTransform().adjusted(by: 2, translation: CGSize(width: 500, height: -300),
      image: image, viewport: viewport)
    XCTAssertEqual(zoom.offset, CGSize(width: 200, height: 0))
    XCTAssertEqual(zoom.adjusted(by: 10, image: image, viewport: viewport).scale, 6)
    XCTAssertEqual(zoom.adjusted(by: 0.1, image: image, viewport: viewport), PhotoTransform())
  }
}
