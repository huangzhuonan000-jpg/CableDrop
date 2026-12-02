import AppKit
import CoreGraphics

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
func color(_ value: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
            blue: CGFloat(value & 255) / 255, alpha: alpha)
}
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}
func paint(_ g: CGContext, _ path: CGPath, _ values: [CGColor], _ from: CGPoint, _ to: CGPoint) {
    g.saveGState()
    g.addPath(path); g.clip()
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: values as CFArray, locations: nil)!
    g.drawLinearGradient(grad, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    g.restoreGState()
}
func stroke(_ g: CGContext, _ p: CGPath, _ c: CGColor, _ w: CGFloat) {
    g.addPath(p); g.setStrokeColor(c); g.setLineWidth(w); g.strokePath()
}
func glow(_ g: CGContext, _ center: CGPoint, _ radius: CGFloat, _ c: UInt32, _ alpha: CGFloat) {
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [color(c,alpha),color(c,0)] as CFArray, locations: [0,1])!
    g.drawRadialGradient(grad,startCenter:center,startRadius:0,endCenter:center,endRadius:radius,options:[])
}
func point(_ x: CGFloat,_ y: CGFloat) -> CGPoint { CGPoint(x:x,y:y) }
func arrow() -> CGPath {
    let path = CGMutablePath()
    path.move(to: point(474,496)); path.addQuadCurve(to: point(499,521), control: point(474,521))
    path.addLine(to: point(653,521)); path.addLine(to: point(653,589))
    path.addQuadCurve(to: point(676,599), control: point(653,611))
    path.addLine(to: point(789,500)); path.addQuadCurve(to: point(789,472), control: point(806,486))
    path.addLine(to: point(677,372)); path.addQuadCurve(to: point(653,382), control: point(653,355))
    path.addLine(to: point(653,448)); path.addLine(to: point(499,448))
    path.addQuadCurve(to: point(474,474), control: point(474,448)); path.closeSubpath()
    return path
}
func make(mac: Bool, at url: URL) throws {
    let space=CGColorSpace(name: CGColorSpace.sRGB)!
    let g=CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:0,space:space,
                    bitmapInfo:(mac ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
    let tile = box(90.112,90.112,843.776,843.776,191)
    if !mac {
        paint(g,box(0,0,1024,1024,0),[color(0x86bdcc),color(0x387393),color(0x174161)],point(130,975),point(825,70))
    }
    if mac {
        g.saveGState(); g.setShadow(offset: CGSize(width:0,height:-13),blur:21,color:color(0x07192e,0.32))
        g.addPath(tile); g.setFillColor(color(0x143450)); g.fillPath(); g.restoreGState()
    }
    paint(g,tile,[color(0x99def0), color(0x26799e),color(0x114870),color(0x092642)],point(160,930),point(830,120))
    g.saveGState(); g.addPath(tile); g.clip()
    glow(g,point(200,850),530,0xd4ffff,0.52); glow(g,point(740,120),445,0x429ccb,0.55)
    let wave=CGMutablePath(); wave.move(to:point(-50,825))
    wave.addCurve(to:point(1080,522),control1:point(370,985),control2:point(520,498))
    wave.addCurve(to:point(-50,600),control1:point(570,740),control2:point(293,617)); wave.closeSubpath()
    paint(g,wave,[color(0xffffff,0.02),color(0xdbffff,0.14),color(0xffffff,0.02)],point(210,940),point(720,480))
    g.restoreGState()
    stroke(g,tile,color(0xffffff,mac ? 0.33 : 0.22),2.6)
    g.saveGState(); g.translateBy(x:444,y:521); g.rotate(by:-0.102); g.translateBy(x:-444,y:-521)
    let phone=box(280,230,311,555,60)
    g.saveGState(); g.setShadow(offset:CGSize(width:12,height:-19),blur:27,color:color(0x05223d,0.66))
    g.addPath(phone); g.setFillColor(color(0xbde8f3)); g.fillPath(); g.restoreGState()
    paint(g,phone,[color(0xffffff),color(0x9fcfdd),color(0x47758c),color(0xd6f7fd)],point(278,766),point(612,264))
    let face=box(290,242,289,532,51)
    paint(g,face,[color(0xabcfd9),color(0x578eae),color(0x83d1e1)],point(307,786),point(533,239))
    let screen=box(303,255,262,506,40)
    paint(g,screen,[color(0xe0fbff,0.96),color(0x9ed8e8),color(0x5599bb),color(0x337098)],point(314,758),point(527,260))
    g.saveGState(); g.addPath(screen); g.clip()
    glow(g,point(354,599),237,0xd7ffff,0.47); glow(g,point(568,270),192,0x3270af,0.55)
    g.restoreGState()
    stroke(g,screen,color(0xf8ffff,0.67),3); stroke(g,phone,color(0xf7ffff,0.77),3.5)
    let island=box(397,723,71,15,7.5); g.addPath(island); g.setFillColor(color(0x315570,0.87)); g.fillPath()
    g.addPath(box(392,272,83,5,2.5)); g.setFillColor(color(0xe4fcff,0.81)); g.fillPath()
    g.restoreGState()
    let aid=arrow()
    g.saveGState(); g.setShadow(offset:CGSize(width:4,height:-13),blur:17,color:color(0x063353,0.62))
    g.translateBy(x:0,y:-9); g.addPath(aid); g.setFillColor(color(0x62afd0)); g.fillPath(); g.restoreGState()
    paint(g,aid,[color(0xffffff),color(0xeaffff),color(0xa8e2f2),color(0x75bcd7)],point(609,586),point(678,378))
    stroke(g,aid,color(0xf2ffff,0.92),4)
    let rep=NSBitmapImageRep(cgImage:g.makeImage()!)
    try rep.representation(using:.png,properties:[:])!.write(to:url)
}
let icons=root.appendingPathComponent("ios/CableDrop/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at:icons,withIntermediateDirectories:true)
try make(mac:true,at:root.appendingPathComponent("mac/Bundle/CableDrop.png"))
try make(mac:false,at:icons.appendingPathComponent("Icon.png"))
