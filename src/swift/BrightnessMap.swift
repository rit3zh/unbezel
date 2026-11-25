//
//  BrightnessMap.swift
//  unbezel
//
//  Created by rit3zh CX on 11/2/26.
//

import AVFoundation
import CoreVideo

/// Per-pixel brightness that is robust to content briefly drawn over the bezel.
///
/// Sampled frames are dealt round-robin into `chunks` peak maps and the result is the
/// per-pixel median of those peaks. A pixel must be bright in several separate samples
/// to count as screen, so an overlay that crosses the bezel for an instant (an animated
/// sticker, a toast) no longer makes the bezel look bright, while screen content that is
/// only bright now and then is still found.
func brightnessMap(_ asset: AVAsset, _ track: AVAssetTrack, width: Int, height: Int, onFrame: (CMTime) -> Void) throws -> [UInt8] {
  let reader = try AVAssetReader(asset: asset)
  let output = AVAssetReaderTrackOutput(
    track: track,
    outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
  )
  reader.add(output)
  reader.startReading()

  let count = width * height
  var peaks = [UInt8](repeating: 0, count: count * Bezel.chunks)
  var sampled = 0
  var index = 0
  while let sample = output.copyNextSampleBuffer() {
    defer { index += 1 }
    onFrame(CMSampleBufferGetPresentationTimeStamp(sample))
    guard index % Bezel.sampleEvery == 0, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
    defer { sampled += 1 }

    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    let offset = (sampled % Bezel.chunks) * count
    peaks.withUnsafeMutableBufferPointer { peaks in
      let peak = peaks.baseAddress! + offset
      for y in 0..<height {
        let row = base + y * stride
        for x in 0..<width where row[x] > peak[y * width + x] {
          peak[y * width + x] = row[x]
        }
      }
    }
    CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
  }

  if reader.status == .failed { throw reader.error! }
  return median(of: peaks, maps: max(1, min(sampled, Bezel.chunks)), count: count)
}

private func median(of peaks: [UInt8], maps: Int, count: Int) -> [UInt8] {
  if maps == 1 { return Array(peaks.prefix(count)) }
  var result = [UInt8](repeating: 0, count: count)
  var values = [UInt8](repeating: 0, count: maps)
  peaks.withUnsafeBufferPointer { peaks in
    for p in 0..<count {
      for k in 0..<maps {
        let value = peaks[k * count + p]
        var j = k
        while j > 0 && values[j - 1] > value {
          values[j] = values[j - 1]
          j -= 1
        }
        values[j] = value
      }
      result[p] = values[maps / 2]
    }
  }
  return result
}
