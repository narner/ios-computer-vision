import AVFoundation
import SwiftUI

@main
struct DemoApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  var body: some Scene { WindowGroup { SegmentDemoView() } }
}

/// Keeps the app in portrait. The camera frames, preview rotation and mask overlay all
/// assume a portrait screen; Info.plist lists every orientation only to satisfy Xcode.
final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(_ application: UIApplication,
    supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { .portrait }
}

struct SegmentDemoView: View {
  @State private var model = SegmentDemoModel()
  @State private var editingPrompt = false
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        Color.black
        CameraPreview(session: model.camera.session)
        if let result = model.result {
          // Masks and boxes draw over the live preview so the camera never pauses.
          // The analyzed frame is cropped to the preview's aspect ratio, so its
          // normalized coordinates map straight onto the screen.
          ResultLayer(result: result).allowsHitTesting(false)
        }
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
    .overlay(alignment: .bottom) { bottomBar.padding(.horizontal, 16).padding(.bottom, 12) }
    .preferredColorScheme(.dark)
    .tint(.mint)
    .sheet(isPresented: $editingPrompt) {
      PromptEditor(prompt: model.prompt) { model.prompt = $0 }
        .presentationDetents([.medium])
    }
    .task {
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
    .onChange(of: model.prompt) { _, _ in model.promptChanged() }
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
      Text("FIND BY NAME").font(.caption.weight(.semibold)).tracking(1.5)
        .accessibilityIdentifier(model.cameraReady ? "liveCameraBadge" : "cameraTitle")
      Spacer()
      if model.isReady {
        Text("CORE AI · ON DEVICE").font(.system(size: 10, weight: .semibold))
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

  private var status: String? {
    if model.isLoading { return "Loading model…" }
    if let error = model.modelError ?? model.searchError { return error }
    if let result = model.result {
      let total = result.objects.count
      let stages = result.stages
      return "\(total) found · \(String(format: "%.2fs", result.elapsed))"
        + String(format: "  (image %.2f · match %.2f · draw %.2f)", stages.image, stages.detect, stages.draw)
    }
    if model.isSearching { return "Looking…" }
    return nil
  }

  /// One chip per prompt: its color, name and live count.
  private var legend: some View {
    HStack(spacing: 6) {
      ForEach(model.result?.counts ?? []) { item in
        HStack(spacing: 5) {
          Circle().fill(item.color.swiftUI).frame(width: 9, height: 9)
          Text(item.prompt).lineLimit(1)
          Text("\(item.count)").monospacedDigit().foregroundStyle(.white.opacity(0.7))
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(.white.opacity(item.count > 0 ? 0.16 : 0.07), in: Capsule())
      }
    }
    .accessibilityIdentifier("legend")
  }

  private var bottomBar: some View {
    VStack(alignment: .leading, spacing: 10) {
      if model.result != nil { legend }
      if let status {
        HStack(spacing: 8) {
          if model.isLoading || (model.isSearching && model.result == nil) {
            ProgressView().controlSize(.small)
          }
          Text(status).font(.subheadline)
            .foregroundStyle(model.modelError != nil || model.searchError != nil ? .orange : .white)
            .lineLimit(2).accessibilityIdentifier("statusText")
        }
      }
      if model.modelError != nil {
        Button("Retry loading model") { model.load() }.font(.subheadline)
      }
      HStack(spacing: 10) {
        Button { editingPrompt = true } label: {
          HStack(spacing: 6) {
            Image(systemName: "text.magnifyingglass").font(.subheadline)
            Text(model.prompt.isEmpty ? "Name some objects" : model.prompt)
              .lineLimit(1).font(.subheadline)
            Image(systemName: "chevron.up.chevron.down").font(.caption2)
          }.frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
          .accessibilityLabel("Change objects: \(model.prompt)").accessibilityIdentifier("editPrompt")
        if model.result != nil && !model.isLive {
          Button { model.clear() } label: {
            Image(systemName: "xmark").font(.body.weight(.semibold))
              .frame(width: 44, height: 44).background(.white.opacity(0.15), in: Circle())
          }.buttonStyle(.plain).accessibilityLabel("Clear")
        }
        Button { model.toggleLive() } label: {
          Image(systemName: model.isLive ? "stop.fill" : "play.fill")
            .font(.body.weight(.semibold)).foregroundStyle(.black)
            .frame(width: 48, height: 48)
            .background(model.canSearch || model.isLive ? Color.mint : Color.gray, in: Circle())
        }.buttonStyle(.plain)
          .accessibilityLabel(model.isLive ? "Stop" : "Find")
          .disabled(!model.canSearch && !model.isLive)
      }
    }
    .padding(14)
    .foregroundStyle(.white)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
  }
}

/// Masks and a labeled outline per object, drawn over the live preview.
private struct ResultLayer: View {
  let result: SegmentationResult

  var body: some View {
    GeometryReader { geometry in
      let size = geometry.size
      ZStack(alignment: .topLeading) {
        if let overlay = result.overlay {
          // The overlay covers the whole analyzed frame, which is the same crop the
          // preview shows, so it stretches straight onto the screen.
          Image(decorative: overlay, scale: 1).resizable().interpolation(.high)
            .frame(width: size.width, height: size.height)
        }
        ForEach(result.objects) { object in
          let rect = CGRect(x: object.box.minX * size.width, y: object.box.minY * size.height,
            width: object.box.width * size.width, height: object.box.height * size.height)
          let color = object.color.swiftUI
          RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 2.5)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
          Text("\(object.label) \(Int((object.score * 100).rounded()))%")
            .font(.caption.weight(.semibold)).foregroundStyle(.black)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(color, in: RoundedRectangle(cornerRadius: 5))
            .offset(x: rect.minX, y: max(0, rect.minY - 24))
        }
      }
    }
    .ignoresSafeArea()
  }
}

private struct PromptEditor: View {
  @State var prompt: String
  let onSave: (String) -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section("What should it find?") {
          TextField("lamp, chair, table", text: $prompt)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .submitLabel(.done).onSubmit(save)
            .accessibilityIdentifier("promptField")
        }
        Section {
          Text("Separate up to four objects with commas. Each gets its own color, and SAM 3 outlines every match.")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
      .navigationTitle("Objects").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", action: save)
            .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }

  private func save() {
    let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    onSave(trimmed)
    dismiss()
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

#Preview { SegmentDemoView() }

extension RGBColor {
  var swiftUI: Color { Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }
}
