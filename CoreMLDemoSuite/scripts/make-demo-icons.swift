import AppKit

// Distinct local app icons; no downloaded artwork.
for (name, symbol, color) in [
  ("Segmentation", "square.3.layers.3d", NSColor.systemPurple),
  ("Matching", "text.viewfinder", NSColor.systemTeal)
] {
  let size = NSSize(width: 1024, height: 1024)
  let image = NSImage(size: size)
  image.lockFocus()
  color.setFill(); NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
  let configuration = NSImage.SymbolConfiguration(pointSize: 460, weight: .medium)
    .applying(.init(paletteColors: [.white]))
  guard let mark = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
    .withSymbolConfiguration(configuration) else { fatalError("Missing SF Symbol") }
  let aspect = mark.size.width / mark.size.height
  let width: CGFloat = 620, height = width / aspect
  mark.draw(in: NSRect(x: (1024-width)/2, y: (1024-height)/2, width: width, height: height))
  image.unlockFocus()
  guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
        let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("PNG") }
  let output = URL(fileURLWithPath: "Resources/\(name).xcassets/AppIcon.appiconset/icon.png")
  try png.write(to: output)
  // lockFocus may use Retina backing scale. Normalize the exported icon size.
  let resize = Process(); resize.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
  resize.arguments = ["-z", "1024", "1024", output.path]
  try resize.run(); resize.waitUntilExit()
  precondition(resize.terminationStatus == 0)
}
