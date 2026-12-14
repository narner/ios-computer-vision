import SwiftUI

@main
struct DemoApp: App {
  var body: some Scene { WindowGroup { DemoView() } }
}

struct DemoView: View {
  @State private var model = PlaybackModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        Color.black
        if let image = model.presentation {
          Image(uiImage: image).resizable().scaledToFill()
            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
        } else if let error = model.error {
          // Never disguise failed inference as a working demo showing raw video.
          VStack(spacing: 20) {
            Text(error).foregroundStyle(.white)
            Button("Try again") { Task { await model.load() } }
          }.padding(32)
        } else if model.isLoading {
          VStack(spacing: 16) {
            ProgressView().tint(.white)
            Text(model.loadingMessage).foregroundStyle(.white)
            #if DEMO_RFDETR
            Text("Loading RF-DETR Nano…").font(.caption).foregroundStyle(.gray)
            #else
            Text("First launch needs internet. Later launches use the saved model.")
              .font(.caption).foregroundStyle(.gray).multilineTextAlignment(.center)
            #endif
          }.padding(32)
        }
      }
    }
    .ignoresSafeArea().statusBarHidden().persistentSystemOverlays(.hidden)
    .task { await model.load() }
    .onDisappear { model.stop() }
    .onChange(of: scenePhase) { _, phase in model.setActive(phase == .active) }
  }
}
