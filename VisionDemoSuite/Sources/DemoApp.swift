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
      if let presentation = model.presentation {
        Image(uiImage: presentation).resizable().scaledToFill()
          .frame(width: geometry.size.width, height: geometry.size.height).clipped()
      } else {
        Color.black
      }
    }
    .ignoresSafeArea().statusBarHidden().persistentSystemOverlays(.hidden).background(.black)
    .task {
      // Hosted unit tests load their own models; avoid a second live Vision pipeline.
      guard NSClassFromString("XCTestCase") == nil,
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
      else { return }
      await model.load()
    }
    .onDisappear { model.stop() }
    .onChange(of: scenePhase, initial: true) { _, phase in
      model.setSceneActive(phase == .active)
    }
  }
}
