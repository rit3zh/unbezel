//
//  PatchRenderer.swift
//  unbezel
//
//  Created by rit3zh CX on 11/2/26.
//

import Accelerate

final class PatchRenderer {
  let patch: Patch
  private var original: [UInt8]
  private var filled: [UInt8]
  private var blurred: [UInt8]
  private var scratch: [UInt8]
  /// Per frame: how much of the original to keep because content is drawn over the bezel.
  private var keep: [UInt8]
  private var keepScratch: [UInt8]

  init(_ patch: Patch) {
    self.patch = patch
    let size = patch.rect.w * patch.rect.h * 4
    original = [UInt8](repeating: 0, count: size)
    filled = original
    blurred = original
    scratch = original
    keep = [UInt8](repeating: 0, count: patch.rect.w * patch.rect.h)
    keepScratch = keep
  }

  func render(_ frame: UnsafeMutablePointer<UInt8>, stride: Int) {
    copyIn(frame, stride: stride)
    fill()
    blur()
    findOverlay()
    blend(into: frame, stride: stride)
  }

  private func copyIn(_ frame: UnsafeMutablePointer<UInt8>, stride: Int) {
    let r = patch.rect
    let rowBytes = r.w * 4
    for y in 0..<r.h {
      original.withUnsafeMutableBytes {
        $0.baseAddress!.advanced(by: y * rowBytes).copyMemory(from: frame + (r.y + y) * stride + r.x * 4, byteCount: rowBytes)
      }
    }
    filled = original
  }

  private func fill() {
    let r = patch.rect
    switch patch.fill {
    case .nearest(let sources):
      for (i, source) in sources.enumerated() where source >= 0 {
        for c in 0..<4 { filled[i * 4 + c] = original[Int(source) * 4 + c] }
      }

    case .interpolate(let inner):
      for y in inner.y..<(inner.y + inner.h) {
        for x in inner.x..<(inner.x + inner.w) {
          let neighbors = [
            (inner.x - 1, y, Float(x - inner.x + 1)),
            (inner.x + inner.w, y, Float(inner.x + inner.w - x)),
            (x, inner.y - 1, Float(y - inner.y + 1)),
            (x, inner.y + inner.h, Float(inner.y + inner.h - y)),
          ]
          let total = neighbors.reduce(0) { $0 + 1 / $1.2 }
          for c in 0..<4 {
            let value = neighbors.reduce(Float(0)) { $0 + Float(original[($1.1 * r.w + $1.0) * 4 + c]) / $1.2 }
            filled[(y * r.w + x) * 4 + c] = UInt8((value / total).rounded())
          }
        }
      }
    }
  }

  private func blur() {
    let r = patch.rect
    let rowBytes = r.w * 4
    filled.withUnsafeMutableBytes { filled in
      blurred.withUnsafeMutableBytes { blurred in
        scratch.withUnsafeMutableBytes { scratch in
          var a = vImage_Buffer(data: filled.baseAddress, height: vImagePixelCount(r.h), width: vImagePixelCount(r.w), rowBytes: rowBytes)
          var b = vImage_Buffer(data: blurred.baseAddress, height: vImagePixelCount(r.h), width: vImagePixelCount(r.w), rowBytes: rowBytes)
          var c = vImage_Buffer(data: scratch.baseAddress, height: vImagePixelCount(r.h), width: vImagePixelCount(r.w), rowBytes: rowBytes)
          let size = UInt32(patch.blur | 1)
          let flags = vImage_Flags(kvImageEdgeExtend)
          vImageBoxConvolve_ARGB8888(&a, &b, nil, 0, 0, size, size, nil, flags)
          vImageBoxConvolve_ARGB8888(&b, &c, nil, 0, 0, size, size, nil, flags)
          vImageBoxConvolve_ARGB8888(&c, &b, nil, 0, 0, size, size, nil, flags)
        }
      }
    }
  }

  /// Marks bezel pixels that are much brighter than the static bezel in this frame, so
  /// something (an animated sticker, a toast) is drawn over the bezel and the original
  /// pixel is the real content. The marks are grown over the anti-aliased screen edge and
  /// softened, so the overlay crosses the edge without a seam.
  private func findOverlay() {
    guard !patch.reference.isEmpty else { return }
    var any = false
    for p in keep.indices {
      let reference = Int(patch.reference[p])
      let i = p * 4
      let luma = (Int(original[i + 2]) * 77 + Int(original[i + 1]) * 150 + Int(original[i]) * 29) >> 8
      let foreign = reference < Int(Bezel.darkThreshold) && luma > reference + Bezel.foreignDelta
      keep[p] = foreign ? 255 : 0
      any = any || foreign
    }
    guard any else { return }
    let r = patch.rect
    let grow = UInt(Corner.margin) * 2 + 3
    keep.withUnsafeMutableBytes { keep in
      keepScratch.withUnsafeMutableBytes { scratch in
        var a = vImage_Buffer(data: keep.baseAddress, height: vImagePixelCount(r.h), width: vImagePixelCount(r.w), rowBytes: r.w)
        var b = vImage_Buffer(data: scratch.baseAddress, height: vImagePixelCount(r.h), width: vImagePixelCount(r.w), rowBytes: r.w)
        let flags = vImage_Flags(kvImageEdgeExtend)
        // Opening: shrink first so stray pixels (corners differ by a pixel or two) vanish
        // and only real overlays survive, then grow across the screen edge and soften.
        vImageMin_Planar8(&a, &b, nil, 0, 0, 3, 3, flags)
        vImageMax_Planar8(&b, &a, nil, 0, 0, grow, grow, flags)
        vImageBoxConvolve_Planar8(&a, &b, nil, 0, 0, 5, 5, 0, flags)
      }
    }
    swap(&keep, &keepScratch)
  }

  private func blend(into frame: UnsafeMutablePointer<UInt8>, stride: Int) {
    let r = patch.rect
    for y in 0..<r.h {
      let row = frame + (r.y + y) * stride + r.x * 4
      for x in 0..<r.w {
        let m = Int(patch.mask[y * r.w + x]) * (255 - Int(keep[y * r.w + x])) / 255
        guard m > 0 else { continue }
        let i = (y * r.w + x) * 4
        for c in 0..<3 {
          row[x * 4 + c] = UInt8((Int(original[i + c]) * (255 - m) + Int(blurred[i + c]) * m + 127) / 255)
        }
      }
    }
  }
}
