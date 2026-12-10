import AppKit
let output = CommandLine.arguments[1]
let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
let box = NSBezierPath(roundedRect: NSRect(x: 48, y: 48, width: 928, height: 928), xRadius: 210, yRadius: 210)
NSGradient(starting: NSColor(calibratedRed: 0.04,green: 0.70,blue: 0.73,alpha: 1), ending: NSColor(calibratedRed: 0.08,green: 0.30,blue: 0.86,alpha: 1))!.draw(in: box, angle: -65)
let symbol = NSImage(systemSymbolName: "map.fill", accessibilityDescription: nil)!.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.white]))!
symbol.draw(in: NSRect(x: 190,y: 190,width: 644,height: 644))
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
