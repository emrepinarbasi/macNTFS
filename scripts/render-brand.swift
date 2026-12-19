import AppKit
import ImageIO
import UniformTypeIdentifiers

// Draw in a 1024-point design space. The small sizes simplify hardware details.
private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
private func color(_ value: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [CGFloat(value>>16)/255, CGFloat((value>>8)&255)/255, CGFloat(value&255)/255, alpha])!
}
private func rounded(_ x: CGFloat,_ y: CGFloat,_ w: CGFloat,_ h: CGFloat,_ r: CGFloat) -> CGPath {
    CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil)
}
private func draw(_ c: CGContext, pixels: Int) {
    let small = pixels <= 32
    func fill(_ path:CGPath, _ ink:CGColor) { c.addPath(path); c.setFillColor(ink); c.fillPath() }
    func stroke(_ path:CGPath, _ ink:CGColor, _ width:CGFloat) {
        c.addPath(path); c.setStrokeColor(ink); c.setLineWidth(width); c.strokePath()
    }
    func gradient(_ path: CGPath, _ colors:[CGColor],_ p:CGPoint,_ q:CGPoint,_ stops:[CGFloat]? = nil) {
        c.saveGState(); c.addPath(path); c.clip()
        let g = CGGradient(colorsSpace:rgb,colors:colors as CFArray,locations:stops)!
        c.drawLinearGradient(g,start:p,end:q,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        c.restoreGState()
    }
    func shadow(_ path:CGPath,_ dy:CGFloat,_ blur:CGFloat,_ ink:CGColor, _ base:CGColor) {
        let s=CGFloat(pixels)/1024
        c.saveGState(); c.setShadow(offset:CGSize(width:0,height:-dy*s),blur:blur*s,color:ink)
        fill(path,base); c.restoreGState()
    }
    func pt(_ x:CGFloat,_ y:CGFloat) -> CGPoint {CGPoint(x:x,y:y)}
    let bg=CGMutablePath()
    bg.move(to:pt(512,100))
    bg.addCurve(to:pt(924,512),control1:pt(888,100),control2:pt(924,136))
    bg.addCurve(to:pt(512,924),control1:pt(924,888),control2:pt(888,924))
    bg.addCurve(to:pt(100,512),control1:pt(136,924),control2:pt(100,888))
    bg.addCurve(to:pt(512,100),control1:pt(100,136),control2:pt(136,100))
    bg.closeSubpath()
    shadow(bg,14,21,color(0x041832,0.30),color(0x042562))
    gradient(bg,[color(0x41d3ff),color(0x097dff),color(0x0847c6),color(0x041d61)],pt(267,82),pt(728,942),[0,0.35,0.71,1])
    stroke(bg,color(0x092464,0.25),2)
    c.saveGState(); c.addPath(bg); c.clip()
    let glow=CGGradient(colorsSpace:rgb, colors:[color(0x6efffa,0.48),color(0x6efffa,0)] as CFArray,locations:[0,1])!
    c.drawRadialGradient(glow,startCenter:pt(332,115),startRadius:0,endCenter:pt(332,115),endRadius:480,options:[])
    stroke(bg,color(0xffffff,0.32),8)
    c.restoreGState()
    let shell=CGMutablePath()
    shell.move(to:pt(292,219+54))
    shell.addCurve(to:pt(363,222),control1:pt(300,239),control2:pt(323,222))
    shell.addLine(to:pt(661,222))
    shell.addCurve(to:pt(732,273),control1:pt(701,222),control2:pt(724,239))
    shell.addLine(to:pt(812,605))
    shell.addCurve(to:pt(745,792),control1:pt(824,743),control2:pt(818,792))
    shell.addLine(to:pt(279,792))
    shell.addCurve(to:pt(212,605),control1:pt(206,792),control2:pt(200,743))
    shell.closeSubpath()
    shadow(shell,30,40,color(0x001336,0.58),color(0xb4c5dd))
    gradient(shell,[color(0x8ba3c3),color(0xfaffff),color(0xbdcde0),color(0xf3f7fc),color(0xb7c7df),color(0x839aba)],pt(208,610),pt(816,610),[0,0.04,0.24,0.5,0.88,1])
    let lid=CGMutablePath()
    lid.move(to:pt(212,612)); lid.addLine(to:pt(292,273))
    lid.addCurve(to:pt(363,222),control1:pt(300,239),control2:pt(323,222))
    lid.addLine(to:pt(661,222))
    lid.addCurve(to:pt(732,273),control1:pt(701,222),control2:pt(724,239))
    lid.addLine(to:pt(812,612))
    lid.addCurve(to:pt(751,584),control1:pt(797,592),control2:pt(779,584))
    lid.addLine(to:pt(273,584))
    lid.addCurve(to:pt(212,612),control1:pt(245,584),control2:pt(227,592))
    lid.closeSubpath()
    gradient(lid,[color(0xd5e1f0),color(0xffffff),color(0xeaf0f9),color(0xacbfdb)],pt(298,208),pt(677,639),[0,0.32,0.63,1])
    stroke(lid,color(0xffffff,0.67),5)
    let rim=rounded(208,581,608,205,71)
    gradient(rim,[color(0xffffff),color(0xd6e3f1),color(0x8399b5)],pt(512,580),pt(512,788))
    let face=rounded(219,592,586,181,61)
    gradient(face,[color(0x3c526e),color(0x18283f),color(0x0b192f)],pt(447,592),pt(494,775))
    stroke(face,color(0x041227,0.85),4)
    let slot = rounded(280,669,small ? 260 : 191,small ? 30 : 24,12)
    stroke(slot,color(0x7e9bbe,0.42),4); fill(slot,color(0x071327))
    if !small {
        gradient(rounded(293,680,165,6,3),[color(0x29354a),color(0x617590),color(0x29354a)],pt(290,681),pt(460,681))
    }
    let lamp=rounded(small ? 640 : 677,small ? 651 : 663,small ? 68 : 43,small ? 68 : 43,small ? 34 : 22)
    stroke(lamp,color(0x021020),10)
    shadow(lamp,0,21,color(0x20ffcd,0.92),color(0x34fbc4))
    gradient(lamp,[color(0xe4fff8),color(0x3bffc8),color(0x00dba0)],pt(690,660),pt(703,708))
    // Four blue panes on the brushed lid, in the plane of the drive.
    let gap:CGFloat = small ? 16 : 9
    func project(_ x:CGFloat,_ y:CGFloat) -> CGPoint {
        pt(512+x*(1+(y-410)*0.00046),y)
    }
    for row in 0...1 {
        for column in 0...1 {
            let x:CGFloat = column==0 ? -135 : gap
            let right:CGFloat = column==0 ? -gap : 135
            let y:CGFloat = row==0 ? 295 : 410+gap
            let bottom:CGFloat = row==0 ? 410-gap : 525
            let pane=CGMutablePath()
            pane.move(to:project(x,y)); pane.addLine(to:project(right,y))
            pane.addLine(to:project(right,bottom)); pane.addLine(to:project(x,bottom)); pane.closeSubpath()
            let shades:[[Int]]=[[0x1bc9ff,0x0079ef],[0x12a8ff,0x005edb],[0x008fff,0x004bcf],[0x006ef1,0x003bb7]]
            let pair=shades[2*row+column]
            shadow(pane,3,2,color(0xffffff,0.96),color(0x0279f6))
            gradient(pane,[color(pair[0]),color(pair[1])],project(x,y),project(right,bottom))
            stroke(pane,color(0x023e9b,0.32),2)
        }
    }
}

@main struct BrandArtwork {
    static func main() throws {
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        func png(_ name:String,_ w:Int,_ h:Int,_ render:(CGContext)->Void) {
            let image = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            image.translateBy(x:0,y:CGFloat(h)); image.scaleBy(x:1,y:-1)
            render(image)
            let file=folder.appendingPathComponent(name)
            let dest=CGImageDestinationCreateWithURL(file as CFURL,UTType.png.identifier as CFString,1,nil)!
            CGImageDestinationAddImage(dest,image.makeImage()!,nil)
            precondition(CGImageDestinationFinalize(dest))
        }
        for size in [16,32,128,256,512] {
            for scale in [1,2] {
                let pixels=size*scale
                png("MacNTFS.iconset/icon_\(size)x\(size)\(scale==1 ? "" : "@2x").png",pixels,pixels) { c in
                    c.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
                    draw(c,pixels:pixels)
                }
            }
        }
        png("MenuBar.png",380,132) { c in
            for i in 0...1 {
                c.setFillColor(color(i==0 ? 0xf3f5f9 : 0x242935)); c.fill(CGRect(x:190*i,y:0,width:190,height:132))
                for (x,s) in [(15,5),(139,2)] {
                    c.saveGState()
                    c.translateBy(x:CGFloat(190*i+x),y:CGFloat(66-9*s))
                    c.scaleBy(x:CGFloat(s),y:CGFloat(s))
                    c.beginTransparencyLayer(auxiliaryInfo:nil)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext:c, flipped:true)
                    BrandIcon.drawStatus()
                    NSGraphicsContext.restoreGraphicsState()
                    if i==1 { c.setBlendMode(.sourceIn); c.setFillColor(color(0xffffff)); c.fill(CGRect(x:0,y:0,width:19,height:18)) }
                    c.endTransparencyLayer()
                    c.restoreGState()
                }
            }
        }
    }
}
