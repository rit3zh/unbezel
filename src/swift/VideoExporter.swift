//
//  VideoExporter.swift
//  unbezel
//
//  Created by rit3zh CX on 11/2/26.
//

import AVFoundation
import CoreVideo

struct VideoExporter {
  let asset: AVAsset
  let videoTrack: AVAssetTrack
  let audioTrack: AVAssetTrack?
  /// Region of the source copied into the output.
  let crop: Rect
  let renderers: [PatchRenderer]
  /// Per-pixel opacity for `crop`. When set, the output is HEVC with alpha (.mov).
  let alpha: [UInt8]?
  let onFrame: (Int) -> Void

  /// Pixels that are not fully opaque, so frames only touch the device outline.
  private let translucent: [(index: Int, alpha: UInt8)]

  init(
    asset: AVAsset, videoTrack: AVAssetTrack, audioTrack: AVAssetTrack?, crop: Rect,
    renderers: [PatchRenderer], alpha: [UInt8]? = nil, onFrame: @escaping (Int) -> Void
  ) {
    self.asset = asset
    self.videoTrack = videoTrack
    self.audioTrack = audioTrack
    self.crop = crop
    self.renderers = renderers
    self.alpha = alpha
    self.onFrame = onFrame
    translucent = alpha.map { alpha in alpha.indices.filter { alpha[$0] < 255 }.map { ($0, alpha[$0]) } } ?? []
  }

  func export(to outputURL: URL) throws -> Int {
    let reader = try AVAssetReader(asset: asset)
    let videoOutput = AVAssetReaderTrackOutput(
      track: videoTrack,
      outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    )
    videoOutput.alwaysCopiesSampleData = false
    reader.add(videoOutput)
    let audioOutput = audioTrack.map { AVAssetReaderTrackOutput(track: $0, outputSettings: nil) }
    if let audioOutput { reader.add(audioOutput) }

    try? FileManager.default.removeItem(at: outputURL)
    let fileType: AVFileType = outputURL.pathExtension.lowercased() == "mov" ? .mov : .mp4
    let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
    let videoInput = makeVideoInput()
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: crop.w,
      kCVPixelBufferHeightKey as String: crop.h,
    ])
    writer.add(videoInput)
    let audioInput = makeAudioInput()
    if let audioInput { writer.add(audioInput) }

    reader.startReading()
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)

    let group = DispatchGroup()
    var frames = 0

    group.enter()
    videoInput.requestMediaDataWhenReady(on: DispatchQueue(label: "video")) {
      while videoInput.isReadyForMoreMediaData {
        guard let sample = videoOutput.copyNextSampleBuffer(), let source = CMSampleBufferGetImageBuffer(sample) else {
          videoInput.markAsFinished()
          group.leave()
          return
        }
        var output: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &output)
        guard let output else { fail("Could not allocate an output frame") }

        renderFrame(from: source, into: output)
        if alpha != nil {
          CVBufferSetAttachment(output, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
        }
        adaptor.append(output, withPresentationTime: CMSampleBufferGetPresentationTimeStamp(sample))
        frames += 1
        onFrame(frames)
      }
    }

    if let audioInput, let audioOutput {
      group.enter()
      audioInput.requestMediaDataWhenReady(on: DispatchQueue(label: "audio")) {
        while audioInput.isReadyForMoreMediaData {
          guard let sample = audioOutput.copyNextSampleBuffer() else {
            audioInput.markAsFinished()
            group.leave()
            return
          }
          audioInput.append(sample)
        }
      }
    }

    group.wait()
    if reader.status == .failed { fail("Reading failed: \(reader.error!)") }

    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    if writer.status != .completed { fail("Writing failed: \(writer.error?.localizedDescription ?? "unknown error")") }

    return frames
  }

  private func renderFrame(from source: CVPixelBuffer, into output: CVPixelBuffer) {
    CVPixelBufferLockBaseAddress(source, .readOnly)
    CVPixelBufferLockBaseAddress(output, [])
    defer {
      CVPixelBufferUnlockBaseAddress(output, [])
      CVPixelBufferUnlockBaseAddress(source, .readOnly)
    }

    let src = CVPixelBufferGetBaseAddress(source)!.assumingMemoryBound(to: UInt8.self)
    let dst = CVPixelBufferGetBaseAddress(output)!.assumingMemoryBound(to: UInt8.self)
    let srcStride = CVPixelBufferGetBytesPerRow(source)
    let dstStride = CVPixelBufferGetBytesPerRow(output)
    for y in 0..<crop.h {
      (dst + y * dstStride).update(from: src + (crop.y + y) * srcStride + crop.x * 4, count: crop.w * 4)
    }
    for renderer in renderers { renderer.render(dst, stride: dstStride) }
    for (index, a) in translucent {
      let px = dst + (index / crop.w) * dstStride + (index % crop.w) * 4
      for c in 0..<3 { px[c] = UInt8((Int(px[c]) * Int(a) + 127) / 255) }
      px[3] = a
    }
  }

  private func makeVideoInput() -> AVAssetWriterInput {
    let sourceArea = videoTrack.naturalSize.width * videoTrack.naturalSize.height
    let bitrate = Double(videoTrack.estimatedDataRate) * Double(crop.w * crop.h) / Double(sourceArea) * 1.1

    var compression: [String: Any] = [
      AVVideoAverageBitRateKey: Int(bitrate),
      AVVideoExpectedSourceFrameRateKey: videoTrack.nominalFrameRate,
      AVVideoAllowFrameReorderingKey: true,
    ]
    if alpha == nil { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }

    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: alpha == nil ? AVVideoCodecType.h264 : AVVideoCodecType.hevcWithAlpha,
      AVVideoWidthKey: crop.w,
      AVVideoHeightKey: crop.h,
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
      AVVideoCompressionPropertiesKey: compression,
    ])
    input.transform = videoTrack.preferredTransform
    input.expectsMediaDataInRealTime = false
    return input
  }

  private func makeAudioInput() -> AVAssetWriterInput? {
    guard let audioTrack else { return nil }
    let input = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: nil,
      sourceFormatHint: (audioTrack.formatDescriptions.first as! CMFormatDescription)
    )
    input.expectsMediaDataInRealTime = false
    return input
  }
}
