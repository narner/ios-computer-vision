import CoreImage
import Foundation
import MLX
import MLXLMCommon
import MLXVLM

struct CameraAnswer: Sendable {
  let text: String
  let elapsed: TimeInterval
  let firstTokenTime: TimeInterval
}

protocol VLMProcessing: Sendable {
  func load(progress: @escaping @Sendable (Double) -> Void) async throws
  func answer(frame: CameraFrame, question: String,
    onUpdate: @escaping @MainActor @Sendable (CameraAnswer) async -> Void) async throws -> CameraAnswer
}

actor VLMEngine: VLMProcessing {
  static let modelID = "HuggingFaceTB/SmolVLM2-500M-Video-Instruct-mlx"
  static let modelRevision = "fa57db46815177fbdfd65cc85a2b3416a8332268"
  private var container: ModelContainer?

  func load(progress: @escaping @Sendable (Double) -> Void) async throws {
    guard container == nil else { return }
    GPU.set(cacheLimit: 128 * 1024 * 1024)
    let remote = ModelConfiguration(id: Self.modelID, revision: Self.modelRevision)
    // ModelConfiguration defaults to HubApi() (Documents/huggingface), while the
    // factory defaults to defaultHubApi (Library/Caches on iOS). Use the same hub
    // for both paths so the completion marker is written beside the actual model.
    let hub = defaultHubApi
    let directory = remote.modelDirectory(hub: hub)
    let marker = directory.appending(path: ".camera-demo-ready-\(Self.modelRevision)")
    container = try await ModelCache.load(marker: marker) { useCache in
      let configuration = useCache ? ModelConfiguration(directory: directory) : remote
      return try await VLMModelFactory.shared.loadContainer(hub: hub, configuration: configuration) {
        progress($0.fractionCompleted)
      }
    }
  }

  func answer(frame: CameraFrame, question: String,
    onUpdate: @escaping @MainActor @Sendable (CameraAnswer) async -> Void) async throws -> CameraAnswer {
    guard let container else { throw EngineError.notLoaded }
    return try await container.perform { context in
      try Task.checkCancellation()
      // Drain preprocessing as well as token generation before releasing the container.
      defer { Stream().synchronize() }
      let start = Date()
      let input = UserInput(
        chat: [.user("\(question)\nAnswer in one short sentence, using no more than 20 words. Do not add explanations or lists.",
          images: [.ciImage(CIImage(cgImage: frame.image))])],
        processing: .init(resize: CGSize(width: 512, height: 512)))
      let prepared = try await context.processor.prepare(input: input)
      try Task.checkCancellation()
      var iterator = try TokenIterator(input: prepared, model: context.model,
        parameters: GenerateParameters(maxTokens: 256, temperature: 0))
      let extraEOS = Set(context.configuration.extraEOSTokens.compactMap {
        context.tokenizer.convertTokenToId($0)
      })
      var tokens: [Int] = []
      var firstTokenTime: TimeInterval = 0
      // Keep generation inside ModelContainer so only one frame owns the model at a time.
      while let token = iterator.next() {
        try Task.checkCancellation()
        if tokens.isEmpty { firstTokenTime = Date().timeIntervalSince(start) }
        if token == context.tokenizer.eosTokenId || token == context.tokenizer.unknownTokenId
          || extraEOS.contains(token) { break }
        tokens.append(token)
        let partial = context.tokenizer.decode(tokens: tokens)
          .trimmingCharacters(in: .whitespacesAndNewlines)
        // Wait for publication so updates cannot arrive after the completed answer.
        if !partial.isEmpty && !partial.hasSuffix("\u{FFFD}") {
          await onUpdate(CameraAnswer(text: partial, elapsed: Date().timeIntervalSince(start),
            firstTokenTime: firstTokenTime))
        }
      }
      let text = context.tokenizer.decode(tokens: tokens).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { throw EngineError.emptyAnswer }
      return CameraAnswer(text: text, elapsed: Date().timeIntervalSince(start), firstTokenTime: firstTokenTime)
    }
  }

  enum EngineError: LocalizedError {
    case notLoaded, emptyAnswer
    var errorDescription: String? {
      switch self {
      case .notLoaded: "Load the model before asking a question."
      case .emptyAnswer: "The model returned no answer. Try a clearer view or another question."
      }
    }
  }
}


/// A completion marker is a hint: iOS can purge individual files from Caches.
/// Retry through the Hub after a cached load fails, preserving reusable downloads.
enum ModelCache {
  static func load<Value: Sendable>(marker: URL,
    using loader: @Sendable (Bool) async throws -> Value) async throws -> Value {
    if FileManager.default.fileExists(atPath: marker.path) {
      do {
        return try await loader(true)
      } catch {
        // Cancellation must not invalidate a healthy cache or trigger a download.
        if error is CancellationError { throw error }
        try Task.checkCancellation()
        try FileManager.default.removeItem(at: marker)
      }
    }
    try Task.checkCancellation()
    let loaded = try await loader(false)
    try Task.checkCancellation()
    try Data().write(to: marker, options: .atomic)
    return loaded
  }
}
