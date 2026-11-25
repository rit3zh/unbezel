//
//  Tuning.swift
//  unbezel
//
//  Created by rit3zh CX on 11/2/26.
//

enum Bezel {
  static let darkThreshold: UInt8 = 35
  static let minRun = 8
  static let edgeInset = 7
  static let sampleEvery = 30
  static let chunks = 5
  static let foreignDelta = 40
}

enum Device {
  static let backgroundTolerance = 6
  static let edgeSoftness = 3
}

enum Corner {
  // The fill is only blended into the corner outside the rounded screen edge plus a few
  // pixels of its anti-aliasing, so the heavy blur never reaches visible content.
  static let margin: Float = 4
  static let feather: Float = 4
  static let blur = 25
}

enum Island {
  static let padding = 6
  static let feather: Float = 10
  static let blur = 15
}
