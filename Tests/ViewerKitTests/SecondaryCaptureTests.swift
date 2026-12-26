import Foundation
import XCTest

@testable import ViewerKit

final class SecondaryCaptureTests: XCTestCase {
  private func elements(_ data: Data) throws -> [UInt32: Data] {
    func word(_ i: Int) -> UInt16 { UInt16(data[i]) | UInt16(data[i + 1]) << 8 }
    var result = [UInt32: Data]()
    var offset = 132
    while offset < data.count {
      guard offset + 8 <= data.count else { throw EditError.invalidDocument }
      let key = UInt32(word(offset)) << 16 | UInt32(word(offset + 2))
      let vr = String(decoding: data[(offset + 4)..<(offset + 6)], as: UTF8.self)
      let long = ["OB", "OW", "SQ", "UN", "UT"].contains(vr)
      var length = Int(word(offset + 6))
      var start = offset + 8
      if long {
        guard offset + 12 <= data.count else { throw EditError.invalidDocument }
        length = Int(word(offset + 8)) | Int(word(offset + 10)) << 16
        start = offset + 12
      }
      guard length % 2 == 0, start + length <= data.count else { throw EditError.invalidDocument }
      result[key] = data.subdata(in: start..<(start + length))
      offset = start + length
    }
    return result
  }
  private func string(_ data: Data?) -> String {
    String(decoding: data ?? Data(), as: UTF8.self).trimmingCharacters(
      in: CharacterSet(charactersIn: " \0"))
  }
  func testPart10AndPixelLayout() throws {
    let rgba = Data([255, 0, 0, 255, 0, 255, 0, 128, 0, 0, 255, 0])
    let data = try SecondaryCapture.encode(rgba: rgba, width: 3, height: 1)
    XCTAssertEqual(String(decoding: data[128..<132], as: UTF8.self), "DICM")
    let tags = try elements(data)
    XCTAssertEqual(string(tags[0x0002_0010]), "1.2.840.10008.1.2.1")
    XCTAssertEqual(string(tags[0x0008_0016]), "1.2.840.10008.5.1.4.1.1.7")
    XCTAssertEqual(string(tags[0x0008_0018]), string(tags[0x0002_0003]))
    XCTAssertEqual(string(tags[0x0028_0301]), "YES")
    XCTAssertEqual(tags[0x0028_0002], Data([3, 0]))
    XCTAssertEqual(tags[0x0028_0010], Data([1, 0]))
    XCTAssertEqual(tags[0x0028_0011], Data([3, 0]))
    XCTAssertEqual(tags[0x7fe0_0010], Data([255, 0, 0, 0, 128, 0, 0, 0, 0, 0]))
    XCTAssertEqual(tags[0x0010_0010], Data())
    XCTAssertEqual(tags[0x0010_0020], Data())
    XCTAssertNil(tags[0x0028_0030])
    XCTAssertNil(tags[0x0020_0032])
    XCTAssertNotNil(tags[0x0020_0020])
  }
  func testFreshUIDsAndBounds() throws {
    let first = try elements(
      SecondaryCapture.encode(rgba: Data([1, 2, 3, 255]), width: 1, height: 1))
    let second = try elements(
      SecondaryCapture.encode(rgba: Data([1, 2, 3, 255]), width: 1, height: 1))
    for key: UInt32 in [0x0008_0018, 0x0020_000d, 0x0020_000e] {
      let uid = string(first[key])
      XCTAssertTrue(uid.hasPrefix("2.25."))
      XCTAssertLessThanOrEqual(uid.count, 64)
      XCTAssertNotEqual(first[key], second[key])
      XCTAssertTrue(uid.allSatisfy { $0.isNumber || $0 == "." })
    }
    XCTAssertThrowsError(try SecondaryCapture.encode(rgba: Data(), width: 1, height: 1))
    XCTAssertThrowsError(try SecondaryCapture.encode(rgba: Data(), width: 0, height: 1))
    XCTAssertThrowsError(try SecondaryCapture.encode(rgba: Data(), width: Int.max, height: 1))
    XCTAssertThrowsError(try SecondaryCapture.encode(rgba: Data(), width: 8192, height: 8192))
  }
}
