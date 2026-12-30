// SPDX-License-Identifier: GPL-3.0-or-later
// Draws the disk window's background: swift background.swift <folder> <name> <picture of the city>, then join both sizes with
// tiffutil -cathidpicheck bg1.png bg2.png -out bg.tiff && tiffutil -lzw bg.tiff -out background.tiff
// The icons stand on a light plate, because Finder draws labels black over a background picture.
import AppKit
let size = NSSize(width:660,height:420), name = CommandLine.arguments[2], city = NSImage(contentsOfFile:CommandLine.arguments[3])!
let pink = NSColor(srgbRed:1,green:0.18,blue:0.54,alpha:1), ink = NSColor(srgbRed:0.06,green:0.05,blue:0.08,alpha:1)
func text(_ s: String, _ font: NSFont, _ y: CGFloat) {
    let a = NSAttributedString(string:s,attributes:[.font:font,.foregroundColor:NSColor.white])
    a.draw(at:NSPoint(x:(size.width-a.size().width)/2,y:y))
}
for scale in [1,2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:660*scale,pixelsHigh:420*scale,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    rep.size = size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    func glow(_ blur: CGFloat, _ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let light = NSShadow(); light.shadowColor = pink; light.shadowBlurRadius = blur*CGFloat(scale); light.shadowOffset = .zero; light.set(); draw()
        NSGraphicsContext.restoreGraphicsState()
    }
    let tall = size.width*city.size.height/city.size.width
    city.draw(in:NSRect(x:0,y:size.height-tall,width:size.width,height:tall))
    let plate = NSBezierPath(roundedRect:NSRect(x:58,y:112,width:544,height:214),xRadius:30,yRadius:30)
    glow(22) { NSColor(srgbRed:0.97,green:0.95,blue:0.98,alpha:1).setFill(); plate.fill() }
    plate.lineWidth = 4; ink.setStroke(); plate.stroke()
    glow(9) { text("Drag \(name) into Applications",.systemFont(ofSize:24,weight:.heavy),346) }
    let arrow = NSBezierPath()
    arrow.move(to:NSPoint(x:288,y:225)); arrow.line(to:NSPoint(x:370,y:225))
    arrow.move(to:NSPoint(x:348,y:247)); arrow.line(to:NSPoint(x:370,y:225)); arrow.line(to:NSPoint(x:348,y:203))
    arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    arrow.lineWidth = 15; ink.setStroke(); arrow.stroke()
    arrow.lineWidth = 7; pink.setStroke(); arrow.stroke()
    text("Then open \(name) from Applications. If macOS blocks it the first time, go to",.systemFont(ofSize:13,weight:.semibold),72)
    text("System Settings, Privacy & Security, and choose Open Anyway.",.systemFont(ofSize:13,weight:.semibold),52)
    try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]+"/bg\(scale).png"))
}
