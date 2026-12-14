import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@main
struct FindInFrameApp: App {
  var body: some Scene { WindowGroup { CameraScreen() } }
}

struct CameraScreen: View {
  @State private var model = CameraModel()
  @Environment(\.scenePhase) private var scenePhase
  @State private var share: SharedCutout?
  @State private var copied = false
  @GestureState private var isDrawing = false
  @State private var stroke = OutlineStroke()
  @State private var copyFailed = false

  var body: some View {
    GeometryReader { safeGeometry in
      GeometryReader { geometry in
        ZStack {
          CameraPreview(session: model.camera.session)
          if let frame = model.frame {
            Image(decorative: frame.image, scale: 1).resizable()
          }
          if let overlay = model.overlay, stroke.points.isEmpty {
            Image(decorative: overlay, scale: 1).resizable()
          }
          if model.drawMode {
            Color.clear.contentShape(Rectangle())
              .gesture(
                DragGesture(minimumDistance: 2)
                  .updating($isDrawing) { _, active, _ in active = true }
                  .onChanged { value in
                    guard canDraw else { stroke.reset(); return }
                    stroke.update(
                      start: normalized(value.startLocation, in: geometry.size),
                      location: normalized(value.location, in: geometry.size))
                  }
                  .onEnded { value in
                    guard canDraw else { stroke.reset(); return }
                    let points = stroke.finish(at: normalized(value.location, in: geometry.size))
                    if !points.isEmpty { model.select(outline: points) }
                  }
              )
              .accessibilityLabel("Draw around the object with your finger")
            Path { path in
              guard let first = stroke.points.first else { return }
              path.move(
                to: CGPoint(x: first.x * geometry.size.width, y: first.y * geometry.size.height))
              for point in stroke.points.dropFirst() {
                path.addLine(
                  to: CGPoint(x: point.x * geometry.size.width, y: point.y * geometry.size.height))
              }
              if stroke.isClosed { path.closeSubpath() }
            }
            .stroke(
              .mint,
              style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [7, 4])
            )
            .allowsHitTesting(false)
          } else {
            Color.clear.contentShape(Rectangle())
              .onTapGesture { point in model.select(at: normalized(point, in: geometry.size)) }
              .accessibilityLabel("Camera. Tap an object to select it.")
          }
          if let cutout = model.cutout {
            Color(white: 0.12)
            Image(decorative: cutout, scale: 1).resizable().scaledToFit().padding(40)
          }
          VStack {
            HStack {
              Text("FIND IN FRAME").font(.caption.weight(.semibold)).tracking(2)
              Spacer()
              Text("CORE ML · ON DEVICE").font(.caption2.weight(.semibold)).foregroundStyle(.mint)
            }
            .padding().background(.black.opacity(0.35))
            Spacer()
            controls
          }
          .padding(.top, safeGeometry.safeAreaInsets.top)
          .padding(.bottom, max(safeGeometry.safeAreaInsets.bottom, 12))
        }
        .foregroundStyle(.white)
        .background(.black)
        .onAppear { model.camera.setPreviewAspectRatio(geometry.size.width / geometry.size.height) }
        .onChange(of: geometry.size) { _, size in
          model.camera.setPreviewAspectRatio(size.width / size.height)
        }
      }
      .ignoresSafeArea(.container)
    }
    .task(id: scenePhase) {
      if scenePhase == .active { await model.activate() } else { await model.deactivate() }
    }
    .onChange(of: isDrawing) { _, active in
      if !active { stroke.gestureDidReset() }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase != .active {
        stroke.reset()
      }
    }
    .onChange(of: model.drawMode) {
      stroke.reset()
    }
    .onChange(of: model.frame?.id) {
      stroke.reset()
    }
    .onChange(of: model.running) { _, running in
      if !running {
        stroke.reset()
      }
    }
    .onChange(of: model.cutout == nil) { _, _ in
      copied = false
      copyFailed = false
    }
    .sheet(item: $share) { item in ShareSheet(image: item.image) }
    .preferredColorScheme(.dark)
  }

  private var canDraw: Bool {
    scenePhase == .active && model.ready && model.frame != nil
      && !model.running && model.cutout == nil
  }

  private func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
    CGPoint(
      x: min(0.999999, max(0, point.x / max(1, size.width))),
      y: min(0.999999, max(0, point.y / max(1, size.height))))
  }

  private var controls: some View {
    VStack(spacing: 12) {
      if model.cutout != nil {
        HStack {
          Button("Back to camera") {
            model.clear()
            copied = false
          }
          Spacer()
          Button(model.running ? "Copying…" : (copied ? "Copied" : "Copy"), systemImage: "doc.on.doc") {
            guard let requestedCutout = model.cutout else { return }
            copyFailed = false
            Task {
              let data = await model.cutoutPNG()
              guard model.cutout === requestedCutout, scenePhase == .active else { return }
              guard let data else {
                copyFailed = true
                return
              }
              UIPasteboard.general.setItems([[UTType.png.identifier: data]])
              copied = true
            }
          }
          .disabled(model.running)
          Button("Share", systemImage: "square.and.arrow.up") {
            if let image = model.cutout { share = SharedCutout(image: UIImage(cgImage: image)) }
          }
        }
        if copyFailed { Text("Could not copy. Please try again.").font(.subheadline) }
      } else {
        Picker(
          "Selection mode",
          selection: Binding(get: { model.drawMode }, set: { model.setDrawMode($0) })
        ) {
          Text("Tap").tag(false)
          Text("Draw outline").tag(true)
        }
        .pickerStyle(.segmented)
        .disabled(!model.ready || model.running)
        HStack {
          Text(model.message).font(.subheadline)
          Spacer()
          if model.running || model.preparing { ProgressView().tint(.mint) }
        }
        if model.frame != nil {
          HStack {
            Button("Live camera", systemImage: "camera") { model.clear() }
            Spacer()
            if model.mask != nil {
              Button("Cut Out", systemImage: "scissors") { Task { await model.makeCutout() } }
                .buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(.black)
                .disabled(model.running)
            }
          }
        }
        if !model.ready && !model.preparing {
          Button("Retry") { Task { await model.activate() } }
        }
      }
    }
    .padding(18).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
    .padding(.horizontal, 16)
  }
}

private struct SharedCutout: Identifiable {
  let id = UUID()
  let image: UIImage
}

private struct ShareSheet: UIViewControllerRepresentable {
  let image: UIImage
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [image], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct CameraPreview: UIViewRepresentable {
  let session: AVCaptureSession
  func makeUIView(context: Context) -> PreviewView {
    let view = PreviewView()
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    return view
  }
  func updateUIView(_ view: PreviewView, context: Context) {}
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
