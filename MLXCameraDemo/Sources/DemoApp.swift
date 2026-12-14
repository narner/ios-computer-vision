import AVFoundation
import SwiftUI

@main
struct DemoApp: App {
  var body: some Scene { WindowGroup { CameraDemoView() } }
}

private enum CameraSheet: String, Identifiable {
  case question, details
  var id: String { rawValue }
}

struct CameraDemoView: View {
  @State private var model = CameraDemoModel()
  @State private var sheet: CameraSheet?
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        Color.black
        CameraPreview(session: model.camera.session)
        LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.75)],
          startPoint: .top, endPoint: .bottom)
          .allowsHitTesting(false)
        if !model.cameraReady { cameraUnavailable }
      }
      .onAppear { updatePreviewSize(geometry.size) }
      .onChange(of: geometry.size) { _, size in updatePreviewSize(size) }
    }
    .ignoresSafeArea()
    .overlay(alignment: .top) { header.padding(.horizontal, 20).padding(.top, 8) }
    .overlay(alignment: .bottom) { bottomOverlay.padding(.horizontal, 16).padding(.bottom, 12) }
    .preferredColorScheme(.dark)
    .tint(.mint)
    .sheet(item: $sheet) { destination in
      switch destination {
      case .question:
        QuestionEditor(question: model.question) { model.question = $0 }
          .presentationDetents([.medium])
      case .details:
        details.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
      }
    }
    .task {
      guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
      #if !targetEnvironment(simulator)
      model.load()
      #endif
      model.setActive(scenePhase == .active)
    }
    .onChange(of: scenePhase) { _, phase in
      model.setActive(phase == .active)
      updateIdleTimer()
    }
    .onChange(of: model.isLive) { _, _ in updateIdleTimer() }
    .onChange(of: model.isLoading) { _, _ in updateIdleTimer() }
    .onChange(of: model.question) { _, _ in model.questionChanged() }
    .onDisappear {
      model.setActive(false)
      UIApplication.shared.isIdleTimerDisabled = false
    }
  }

  private func updatePreviewSize(_ size: CGSize) {
    guard size.height > 0 else { return }
    model.camera.setPreviewAspectRatio(size.width / size.height)
  }

  private func updateIdleTimer() {
    UIApplication.shared.isIdleTimerDisabled = scenePhase == .active && (model.isLive || model.isLoading)
  }

  private var header: some View {
    HStack(spacing: 8) {
      Text("ASK THE CAMERA").font(.caption.weight(.semibold)).tracking(1.5)
        .accessibilityIdentifier(model.cameraReady ? "liveCameraBadge" : "cameraTitle")
      Spacer()
      if model.isReady {
        Text("MLX · ON DEVICE").font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.mint).accessibilityIdentifier("modelReady")
      }
    }
    .foregroundStyle(.white)
    .shadow(color: .black.opacity(0.5), radius: 8)
  }

  private var cameraUnavailable: some View {
    VStack(spacing: 12) {
      Image(systemName: "camera").font(.largeTitle)
      Text(model.cameraError ?? "Starting camera…").multilineTextAlignment(.center)
      if model.cameraError != nil {
        HStack {
          Button("Try again") { model.setActive(true) }
          Button("Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
          }
        }.buttonStyle(.bordered)
      }
    }.padding(32)
  }

  private var bottomOverlay: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.isLoading {
        HStack(spacing: 10) {
          ProgressView().controlSize(.small)
          Text(model.progress < 1 ? "Preparing model · \(Int(model.progress * 100))%" : "Loading model…")
            .font(.subheadline)
        }
      }
      if let error = model.modelError {
        Text(error).font(.caption).foregroundStyle(.orange).lineLimit(3)
        Button("Retry model download") { model.load() }.font(.subheadline)
      }
      if let error = model.answerError {
        Text(error).font(.caption).foregroundStyle(.orange).lineLimit(3)
      }
      if let answer = model.answer {
        VStack(alignment: .leading, spacing: 5) {
          ScrollView(.vertical) {
            Text(answer.text).font(.headline).fontWeight(.medium)
              .fixedSize(horizontal: false, vertical: true)
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, alignment: .topLeading)
              .accessibilityIdentifier("answerText")
          }
          .frame(height: 170)
          HStack(spacing: 6) {
            Text(String(format: "%.1fs", answer.elapsed))
            if model.isAnswering { Text("· Updating…") }
            Button("· Details") { sheet = .details }
              .buttonStyle(.plain).foregroundStyle(.white.opacity(0.5))
          }.font(.caption2).foregroundStyle(.white.opacity(0.7))
        }.frame(maxWidth: .infinity, alignment: .leading)
      } else if model.isAnswering {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("Looking…").font(.subheadline)
        }
      }
      HStack(spacing: 10) {
        Button { sheet = .question } label: {
          HStack(spacing: 6) {
            Text(model.question.isEmpty ? "Enter a question" : model.question)
              .lineLimit(1).font(.subheadline)
            Image(systemName: "chevron.up.chevron.down").font(.caption2)
          }.frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Change question: \(model.question)").accessibilityIdentifier("editQuestion")
        Button { model.toggleLive() } label: {
          Image(systemName: model.isLive ? "stop.fill" : "play.fill")
            .font(.body.weight(.semibold)).foregroundStyle(.black)
            .frame(width: 48, height: 48)
            .background(model.canAsk || model.isLive ? Color.mint : Color.gray, in: Circle())
        }.buttonStyle(.plain)
          .accessibilityLabel(model.isLive ? "Stop" : "Live answers")
          .disabled(!model.canAsk && !model.isLive)
      }
    }
    .padding(14)
    .foregroundStyle(.white)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
  }

  private var details: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let answer = model.answer {
            Text(model.answeredQuestion).font(.headline)
            Text(answer.text).textSelection(.enabled)
            Text(String(format: "Answer %.1fs · First token %.1fs", answer.elapsed, answer.firstTokenTime))
          }
          if model.isLoading {
            Text("Keep the app open for the first model download. Future launches use the saved model.")
          }
        }.padding(20)
      }
      .navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } } }
    }
  }
}

private struct QuestionEditor: View {
  @State var question: String
  let onSave: (String) -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section("Ask about what you see") {
          TextField("Your question", text: $question, axis: .vertical)
            .lineLimit(1...3).accessibilityIdentifier("questionField")
        }
      }
      .navigationTitle("Question").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { onSave(question.trimmingCharacters(in: .whitespacesAndNewlines)); dismiss() }
            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }
}

private struct CameraPreview: UIViewRepresentable {
  let session: AVCaptureSession
  func makeUIView(context: Context) -> PreviewView {
    let view = PreviewView()
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    return view
  }
  func updateUIView(_ uiView: PreviewView, context: Context) {}
}

private final class PreviewView: UIView {
  override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
  var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
  override func layoutSubviews() {
    super.layoutSubviews()
    if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
      connection.videoRotationAngle = 90
    }
  }
}

#Preview { CameraDemoView() }
