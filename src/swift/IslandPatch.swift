//
//  IslandPatch.swift
//  unbezel
//
//  Created by rit3zh CX on 11/2/26.
//

func islandPatch(_ island: Rect, screen: Rect, brightness: [UInt8], width: Int) -> Patch {
  let margin = Int(Island.feather) + Island.blur
  // The island can sit closer to the screen edge than the feather and blur margin, so the
  // patch is clipped to the screen. The inner rect keeps a one pixel ring inside the patch
  // for the interpolation to read from.
  let ix = island.x - screen.x
  let iy = island.y - screen.y
  let x0 = max(ix - margin, 0)
  let y0 = max(iy - margin, 0)
  let x1 = min(ix + island.w + margin, screen.w)
  let y1 = min(iy + island.h + margin, screen.h)
  let rect = Rect(x: x0, y: y0, w: max(x1 - x0, 0), h: max(y1 - y0, 0))

  let innerX0 = max(ix - x0, 1)
  let innerY0 = max(iy - y0, 1)
  let innerX1 = min(ix + island.w - x0, rect.w - 1)
  let innerY1 = min(iy + island.h - y0, rect.h - 1)
  let inner = Rect(x: innerX0, y: innerY0, w: max(innerX1 - innerX0, 0), h: max(innerY1 - innerY0, 0))

  var mask = [UInt8](repeating: 0, count: rect.w * rect.h)
  for y in 0..<rect.h {
    for x in 0..<rect.w {
      let dx = max(inner.x - x, 0, x - (inner.x + inner.w - 1))
      let dy = max(inner.y - y, 0, y - (inner.y + inner.h - 1))
      mask[y * rect.w + x] = smoothFalloff(Float(dx * dx + dy * dy).squareRoot() / Island.feather)
    }
  }
  let reference = referenceBrightness(brightness, width: width, screen: screen, rect: rect)
  return Patch(rect: rect, fill: .interpolate(inner), mask: mask, blur: Island.blur, reference: reference)
}
