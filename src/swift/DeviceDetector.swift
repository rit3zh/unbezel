//
//  DeviceDetector.swift
//  unbezel
//

import Accelerate

struct DeviceCutout {
  /// The device's bounding box in source pixels (even width and height).
  var rect: Rect
  /// Opacity for every pixel of `rect`, row-major, `rect.w * rect.h` bytes.
  var alpha: [UInt8]
}

/// Finds the whole device (metal frame, bezel, side buttons) in a recording of the
/// Simulator window and returns its outline as an alpha mask.
///
/// The window background is a flat colour, so it is flood-filled inward from the image
/// border. The device is the connected non-background shape that contains the screen.
/// Title bar and toolbar controls are separate shapes and are left out.
func detectDevice(_ brightness: [UInt8], width: Int, height: Int, screen: Rect) -> DeviceCutout {
  let inset = min(4, width / 4, height / 4)
  func ring(_ visit: (Int) -> Void) {
    for x in inset..<(width - inset) {
      visit(inset * width + x)
      visit((height - 1 - inset) * width + x)
    }
    for y in (inset + 1)..<(height - 1 - inset) {
      visit(y * width + inset)
      visit(y * width + width - 1 - inset)
    }
  }

  var histogram = [Int](repeating: 0, count: 256)
  var ringCount = 0
  ring {
    histogram[Int(brightness[$0])] += 1
    ringCount += 1
  }
  let background = histogram.indices.max { histogram[$0] < histogram[$1] }!
  let isBackground = { (p: Int) in abs(Int(brightness[p]) - background) <= Device.backgroundTolerance }
  var matching = 0
  ring { if isBackground($0) { matching += 1 } }
  if matching * 2 < ringCount {
    fail("--device needs a recording that shows the Simulator window around the phone; this one is already cropped to the device")
  }

  // 0 = unvisited, 1 = window background, 2 = device
  var label = [UInt8](repeating: 0, count: width * height)
  var stack: [Int32] = []
  ring {
    if label[$0] == 0 && isBackground($0) {
      label[$0] = 1
      stack.append(Int32($0))
    }
  }
  floodFill(&label, &stack, width: width, height: height, mark: 1) { isBackground($0) }

  let center = (screen.y + screen.h / 2) * width + screen.x + screen.w / 2
  if label[center] != 0 { fail("Could not separate the device from the window background") }
  label[center] = 2
  stack.append(Int32(center))
  floodFill(&label, &stack, width: width, height: height, mark: 2) { _ in true }

  var minX = width, minY = height, maxX = -1, maxY = -1
  for y in 0..<height {
    for x in 0..<width where label[y * width + x] == 2 {
      minX = min(minX, x)
      maxX = max(maxX, x)
      minY = min(minY, y)
      maxY = max(maxY, y)
    }
  }
  let pad = Device.edgeSoftness
  var rect = Rect(x: max(0, minX - pad), y: max(0, minY - pad), w: 0, h: 0)
  rect.w = evenSpan(from: &rect.x, to: min(width, maxX + 1 + pad), limit: width)
  rect.h = evenSpan(from: &rect.y, to: min(height, maxY + 1 + pad), limit: height)

  var hard = [UInt8](repeating: 0, count: rect.w * rect.h)
  for y in 0..<rect.h {
    for x in 0..<rect.w where label[(rect.y + y) * width + rect.x + x] == 2 {
      hard[y * rect.w + x] = 255
    }
  }
  var alpha = hard
  hard.withUnsafeMutableBytes { src in
    alpha.withUnsafeMutableBytes { dst in
      var a = vImage_Buffer(data: src.baseAddress, height: vImagePixelCount(rect.h), width: vImagePixelCount(rect.w), rowBytes: rect.w)
      var b = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(rect.h), width: vImagePixelCount(rect.w), rowBytes: rect.w)
      let size = UInt32(Device.edgeSoftness | 1)
      vImageBoxConvolve_Planar8(&a, &b, nil, 0, 0, size, size, 0, vImage_Flags(kvImageEdgeExtend))
    }
  }
  return DeviceCutout(rect: rect, alpha: alpha)
}

/// Width of `start..<end`, grown or shrunk by one pixel to be even (video encoders need it).
private func evenSpan(from start: inout Int, to end: Int, limit: Int) -> Int {
  var span = end - start
  if span % 2 == 1 {
    if end < limit { span += 1 }
    else if start > 0 { start -= 1; span += 1 }
    else { span -= 1 }
  }
  return span
}

private func floodFill(
  _ label: inout [UInt8], _ stack: inout [Int32], width: Int, height: Int, mark: UInt8, _ include: (Int) -> Bool
) {
  while let top = stack.popLast() {
    let p = Int(top)
    let x = p % width
    let y = p / width
    for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < width && ny < height {
      let n = ny * width + nx
      if label[n] == 0 && include(n) {
        label[n] = mark
        stack.append(Int32(n))
      }
    }
  }
}
