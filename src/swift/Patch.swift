//
//  Patch.swift
//  unbezel
//
//  Created by rit3zh CX on 11/2/26.
//

struct Patch {
  enum Fill {
    case nearest([Int32])
    case interpolate(Rect)
  }

  var rect: Rect
  var fill: Fill
  var mask: [UInt8]
  var blur: Int
  /// Static brightness of the source under the patch (bezel is dark here). Pixels that are
  /// normally bezel but light up in a frame hold content drawn over the bezel, such as an
  /// animated sticker, and are kept as they are instead of being filled.
  var reference: [UInt8]
}

func referenceBrightness(_ brightness: [UInt8], width: Int, screen: Rect, rect: Rect) -> [UInt8] {
  var reference = [UInt8](repeating: 0, count: rect.w * rect.h)
  for y in 0..<rect.h {
    for x in 0..<rect.w {
      reference[y * rect.w + x] = brightness[(screen.y + rect.y + y) * width + screen.x + rect.x + x]
    }
  }
  return reference
}

func smoothFalloff(_ t: Float) -> UInt8 {
  let t = min(max(t, 0), 1)
  return UInt8(((1 - t * t * (3 - 2 * t)) * 255).rounded())
}
