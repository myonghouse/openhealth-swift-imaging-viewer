import Foundation

public enum SecondaryCapture {
  public enum ExportError: Error { case invalidPixels, imageTooLarge }
  private static let sopClass = "1.2.840.10008.5.1.4.1.1.7"

  /// Exports displayed pixels without copying source patient identifiers or spatial calibration.
  /// RGBA alpha is composited over black. Pixel content may still contain identifying information.
  public static func encode(rgba: Data, width: Int, height: Int) throws -> Data {
    guard width > 0, height > 0, width <= 8192, height <= 8192 else {
      throw ExportError.imageTooLarge
    }
    guard width * height <= 16 * 1024 * 1024 else { throw ExportError.imageTooLarge }
    guard rgba.count == width * height * 4 else { throw ExportError.invalidPixels }
    let instance = uid()
    let study = uid()
    let series = uid()
    var meta = Data()
    meta.append(element(0x0002, 0x0001, "OB", Data([0, 1])))
    meta.append(text(0x0002, 0x0002, "UI", sopClass))
    meta.append(text(0x0002, 0x0003, "UI", instance))
    meta.append(text(0x0002, 0x0010, "UI", "1.2.840.10008.1.2.1"))
    meta.append(text(0x0002, 0x0012, "UI", "2.25.219401873607823133905163603053098390171"))
    meta.append(text(0x0002, 0x0013, "SH", "OH_VIEWER_1"))
    var output = Data(repeating: 0, count: 128)
    output.append(Data("DICM".utf8))
    var length = Data()
    u32(UInt32(meta.count), to: &length)
    output.append(element(0x0002, 0x0000, "UL", length))
    output.append(meta)
    output.append(text(0x0008, 0x0005, "CS", "ISO_IR 192"))
    output.append(text(0x0008, 0x0008, "CS", "DERIVED\\SECONDARY"))
    output.append(text(0x0008, 0x0016, "UI", sopClass))
    output.append(text(0x0008, 0x0018, "UI", instance))
    output.append(text(0x0008, 0x0020, "DA", ""))
    output.append(text(0x0008, 0x0030, "TM", ""))
    output.append(text(0x0008, 0x0050, "SH", ""))
    output.append(text(0x0008, 0x0060, "CS", "OT"))
    output.append(text(0x0008, 0x0064, "CS", "WSD"))
    output.append(text(0x0008, 0x0070, "LO", "OpenHealth"))
    output.append(text(0x0008, 0x0090, "PN", ""))
    output.append(text(0x0008, 0x103e, "LO", "Rendered secondary capture"))
    output.append(
      text(0x0008, 0x2111, "ST", "Rendered RGB secondary capture; no spatial calibration."))
    output.append(text(0x0010, 0x0010, "PN", ""))
    output.append(text(0x0010, 0x0020, "LO", ""))
    output.append(text(0x0010, 0x0030, "DA", ""))
    output.append(text(0x0010, 0x0040, "CS", ""))
    output.append(text(0x0020, 0x000d, "UI", study))
    output.append(text(0x0020, 0x000e, "UI", series))
    output.append(text(0x0020, 0x0010, "SH", ""))
    output.append(text(0x0020, 0x0011, "IS", "1"))
    output.append(text(0x0020, 0x0013, "IS", "1"))
    output.append(text(0x0020, 0x0020, "CS", ""))
    output.append(short(0x0028, 0x0002, 3))
    output.append(text(0x0028, 0x0004, "CS", "RGB"))
    output.append(short(0x0028, 0x0006, 0))
    output.append(short(0x0028, 0x0010, UInt16(height)))
    output.append(short(0x0028, 0x0011, UInt16(width)))
    output.append(short(0x0028, 0x0100, 8))
    output.append(short(0x0028, 0x0101, 8))
    output.append(short(0x0028, 0x0102, 7))
    output.append(short(0x0028, 0x0103, 0))
    output.append(text(0x0028, 0x0301, "CS", "YES"))
    output.append(text(0x0028, 0x2110, "CS", "00"))
    var rgb = Data(count: width * height * 3)
    rgb.withUnsafeMutableBytes { destination in
      rgba.withUnsafeBytes { source in
        let src = source.bindMemory(to: UInt8.self)
        let dst = destination.bindMemory(to: UInt8.self)
        for pixel in 0..<(width * height) {
          let alpha = UInt16(src[pixel * 4 + 3])
          for channel in 0..<3 {
            dst[pixel * 3 + channel] = UInt8((UInt16(src[pixel * 4 + channel]) * alpha + 127) / 255)
          }
        }
      }
    }
    output.append(element(0x7fe0, 0x0010, "OB", rgb))
    return output
  }
  private static func uid() -> String {
    var bytes = UUID().uuid
    let raw = withUnsafeBytes(of: &bytes) { Array($0) }
    var digits: [Int] = [0]
    for byte in raw {
      var carry = Int(byte)
      for i in digits.indices {
        let value = digits[i] * 256 + carry
        digits[i] = value % 10
        carry = value / 10
      }
      while carry > 0 {
        digits.append(carry % 10)
        carry /= 10
      }
    }
    return "2.25." + digits.reversed().map(String.init).joined()
  }
  private static func u16(_ v: UInt16, to data: inout Data) {
    data.append(UInt8(v & 255))
    data.append(UInt8(v >> 8))
  }
  private static func u32(_ v: UInt32, to data: inout Data) {
    for shift in stride(from: 0, to: 32, by: 8) { data.append(UInt8((v >> shift) & 255)) }
  }
  private static func text(_ group: UInt16, _ tag: UInt16, _ vr: String, _ value: String) -> Data {
    var bytes = Data(value.utf8)
    if bytes.count % 2 != 0 { bytes.append(vr == "UI" ? 0 : 32) }
    return element(group, tag, vr, bytes)
  }
  private static func short(_ group: UInt16, _ tag: UInt16, _ value: UInt16) -> Data {
    var bytes = Data()
    u16(value, to: &bytes)
    return element(group, tag, "US", bytes)
  }
  private static func element(_ group: UInt16, _ tag: UInt16, _ vr: String, _ bytes: Data) -> Data {
    var data = Data()
    u16(group, to: &data)
    u16(tag, to: &data)
    data.append(Data(vr.utf8))
    let paddedLength = bytes.count + (bytes.count % 2)
    if ["OB", "OW", "SQ", "UN", "UT"].contains(vr) {
      u16(0, to: &data)
      u32(UInt32(paddedLength), to: &data)
    } else {
      u16(UInt16(paddedLength), to: &data)
    }
    data.append(bytes)
    if bytes.count % 2 != 0 { data.append(0) }
    return data
  }
}
