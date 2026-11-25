//
//  CornerPatches.swift
//  unbezel
//
//  Created by rit3zh CX on 11/2/26.
//

/// The four screen corners share one shape, so it is measured on all four and combined
/// per row. Content that sits over one corner for a while (a sticker, a toast) is outvoted
/// by the other three instead of bending that corner's outline.
func cornerPatches(_ brightness: [UInt8], width: Int, screen: Rect, radius: Int) -> [Patch] {
  let reach = 60
  let box = min(Int(Double(radius) * 1.15) + Int(Corner.margin + Corner.feather), screen.w / 2, screen.h / 2)
  let corners = [(false, false), (true, false), (false, true), (true, true)]
  let orient = { (corner: (Bool, Bool)) in
    (x: { (i: Int) in corner.0 ? screen.w - 1 - i : i }, y: { (j: Int) in corner.1 ? screen.h - 1 - j : j })
  }

  // Per-row depth of the bezel into the box, measured on each corner, then the median.
  let cutsByCorner = corners.map { corner -> [Int] in
    let (toX, toY) = orient(corner)
    return (0..<box).map { j in
      let sy = screen.y + toY(j)
      let edge = plateauEdge(reach + box) { brightness[sy * width + screen.x + toX($0 - reach)] }
      return edge < 0 ? box : max(0, edge - reach)
    }
  }
  let cuts = (0..<box).map { j -> Int in
    let sorted = cutsByCorner.map { $0[j] }.sorted()
    return (sorted[1] + sorted[2]) / 2
  }

  // Static brightness under the box in corner-local coordinates. Overlays only ever add
  // light, so the second-darkest corner is a clean picture of the bezel.
  let references = corners.map { corner -> [UInt8] in
    let (toX, toY) = orient(corner)
    var reference = [UInt8](repeating: 0, count: box * box)
    for j in 0..<box {
      for i in 0..<box {
        reference[j * box + i] = brightness[(screen.y + toY(j)) * width + screen.x + toX(i)]
      }
    }
    return reference
  }
  var reference = [UInt8](repeating: 0, count: box * box)
  for p in 0..<(box * box) {
    reference[p] = references.map { $0[p] }.sorted()[1]
  }

  var outside = [Bool](repeating: false, count: box * box)
  for j in 0..<box {
    for i in 0..<min(cuts[j], box) { outside[j * box + i] = true }
  }
  // Overlays are only looked for deep inside the bezel: the corners differ by a pixel or
  // so, and the anti-aliased edge would otherwise read as content drawn over the bezel.
  let isOutside = { (i: Int, j: Int) in i >= box || j >= box || outside[j * box + i] }
  for j in 0..<box {
    for i in 0..<box where !(isOutside(i + 6, j) && isOutside(i, j + 6) && isOutside(i + 4, j + 4)) {
      reference[j * box + i] = 255
    }
  }
  var border: [(Int, Int)] = []
  for j in 0..<box {
    for i in 0..<box where outside[j * box + i] {
      if (i + 1 < box && !outside[j * box + i + 1]) || (j + 1 < box && !outside[(j + 1) * box + i]) {
        border.append((i, j))
      }
    }
  }
  var dist = [Float](repeating: 0, count: box * box)
  for j in 0..<box {
    for i in 0..<box where !outside[j * box + i] {
      var best = Int.max
      for (bi, bj) in border {
        best = min(best, (bi - i) * (bi - i) + (bj - j) * (bj - j))
      }
      dist[j * box + i] = border.isEmpty ? .infinity : Float(best).squareRoot()
    }
  }

  var clean: [(Int, Int)] = []
  for j in 0..<box {
    for i in 0..<box where dist[j * box + i] >= Corner.margin && dist[j * box + i] < Corner.margin + 1.5 {
      clean.append((i, j))
    }
  }
  // Nearest clean pixel and blend weight for every pixel, in corner-local coordinates.
  var nearest = [Int](repeating: -1, count: box * box)
  var weight = [UInt8](repeating: 0, count: box * box)
  for j in 0..<box {
    for i in 0..<box {
      let d = dist[j * box + i]
      if d < Corner.margin {
        var best = Int.max
        var source = j * box + i
        for (ci, cj) in clean {
          let dd = (ci - i) * (ci - i) + (cj - j) * (cj - j)
          if dd < best {
            best = dd
            source = cj * box + ci
          }
        }
        nearest[j * box + i] = source
        weight[j * box + i] = 255
      } else {
        weight[j * box + i] = smoothFalloff((d - Corner.margin) / Corner.feather)
      }
    }
  }

  return corners.map { corner in
    let (toX, toY) = orient(corner)
    let rect = Rect(x: corner.0 ? screen.w - box : 0, y: corner.1 ? screen.h - box : 0, w: box, h: box)
    let local = { (p: Int) in (toY(p / box) - rect.y) * box + (toX(p % box) - rect.x) }

    var sources = [Int32](repeating: -1, count: box * box)
    var mask = [UInt8](repeating: 0, count: box * box)
    var patchReference = [UInt8](repeating: 0, count: box * box)
    for p in 0..<(box * box) {
      let l = local(p)
      if nearest[p] >= 0 { sources[l] = Int32(local(nearest[p])) }
      mask[l] = weight[p]
      patchReference[l] = reference[p]
    }
    return Patch(rect: rect, fill: .nearest(sources), mask: mask, blur: Corner.blur, reference: patchReference)
  }
}
