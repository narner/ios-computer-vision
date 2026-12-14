import Foundation

struct TextMatch: Sendable {
  let text: String
  let similarity: Float // cosine similarity, NOT a probability
}

struct MatchingPrompt: Sendable {
  let text: String
  let tokens: [Int]
}

enum MatchingPrompts {
  // Reproducible fixed-prompt tokenization: scripts/prompt-tokens.py.
  // Only token IDs are stored. Text embeddings are computed on-device.
  static let all = [
    MatchingPrompt(text: "A pink flower", tokens: [49406, 320, 3360, 4055, 49407]),
    MatchingPrompt(text: "A person walking in a forest", tokens: [49406, 320, 2533, 3941, 530, 320, 4167, 49407]),
    MatchingPrompt(text: "A person doing jumping jacks", tokens: [49406, 320, 2533, 1960, 11476, 19649, 49407])
  ]
}

enum EmbeddingMath {
  static func normalized(_ values: [Float]) throws -> [Float] {
    guard values.count == 512, values.allSatisfy(\.isFinite) else {
      throw DemoError.invalidOutput("Expected finite 512-element CLIP embedding")
    }
    let norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
    guard norm.isFinite, norm > 0.000001 else { throw DemoError.invalidOutput("Zero CLIP embedding") }
    return values.map { $0 / norm }
  }

  static func dot(_ a: [Float], _ b: [Float]) throws -> Float {
    guard a.count == 512, b.count == a.count, a.allSatisfy(\.isFinite), b.allSatisfy(\.isFinite) else {
      throw DemoError.invalidOutput("Mismatched CLIP embeddings")
    }
    return max(-1, min(1, zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }))
  }
}
