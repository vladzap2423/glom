import XCTest

@testable import PingVelaMac

final class MediaLayoutTests: XCTestCase {
  func testVoicePlayerHidesOnlyItsOwnPlaceholder() {
    for label in ["［Голосовое сообщение］", "[Голосовое сообщение]", "Голосовое сообщение"] {
      XCTAssertEqual(MediaLayout.caption(" " + label + "\n", hasVoice: true), "")
      XCTAssertEqual(MediaLayout.caption(label, hasVoice: false), label)
    }
    let caption = "  [Голосовое сообщение] с пояснениями\n"
    XCTAssertEqual(MediaLayout.caption(caption, hasVoice: true), caption)
    XCTAssertEqual(MediaLayout.caption("Привет", hasVoice: true), "Привет")
  }

  func testOnlyMatchingSyntheticCaptionsAreHidden() {
    for label in ["[Фото]", "［Фото］"] {
      XCTAssertEqual(MediaLayout.caption(" " + label + "\n", hasVoice: false, visual: .photo), "")
      XCTAssertEqual(MediaLayout.caption(label, hasVoice: false), label)
      XCTAssertEqual(MediaLayout.caption(label, hasVoice: false, visual: .video), label)
    }
    for label in ["Фото", "[Фото] с прогулки", "  Подпись к фотографии\n"] {
      XCTAssertEqual(MediaLayout.caption(label, hasVoice: false, visual: .photo), label)
    }
  }

  func testCompactPortraitPreview() {
    let size = MediaLayout.fittedSize(imageSize: CGSize(width: 900, height: 1200), maxSize: MediaLayout.previewLimit)
    XCTAssertEqual(size, CGSize(width: 225, height: 300))
  }

  func testLandscapePhotoKeepsAspectAndFitsWidth() {
    let size = MediaLayout.fittedSize(
      imageSize: CGSize(width: 1600, height: 900), maxSize: CGSize(width: 310, height: 360))
    XCTAssertEqual(size.width, 310, accuracy: 0.001)
    XCTAssertEqual(size.height, 174.375, accuracy: 0.001)
  }

  func testPortraitPhotoFitsHeightWithoutDistortion() {
    let size = MediaLayout.fittedSize(
      imageSize: CGSize(width: 900, height: 1600), maxSize: CGSize(width: 310, height: 360))
    XCTAssertEqual(size.width, 202.5, accuracy: 0.001)
    XCTAssertEqual(size.height, 360, accuracy: 0.001)
  }

  func testSmallPhotoIsNotUpscaled() {
    let size = MediaLayout.fittedSize(
      imageSize: CGSize(width: 100, height: 70), maxSize: CGSize(width: 310, height: 360))
    XCTAssertEqual(size, CGSize(width: 100, height: 70))
  }

  func testInvalidDimensionsProduceEmptySize() {
    XCTAssertEqual(
      MediaLayout.fittedSize(imageSize: .zero, maxSize: CGSize(width: 310, height: 360)), .zero)
  }
}
