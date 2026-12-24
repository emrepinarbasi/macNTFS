import AppKit
// Draw a Finder background at 1x and 2x. All text is outside the app icon hit area.
let title=CommandLine.arguments[1]
let silicon=title=="Apple Silicon"
let size=NSSize(width:692,height:388)
for scale in [1,2] {
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:692*scale,pixelsHigh:388*scale,
        bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    rep.size=size
    let ctx=NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.current=ctx
    func ink(_ n:Int)->NSColor {NSColor(srgbRed:CGFloat(n>>16)/255,green:CGFloat((n>>8)&255)/255,blue:CGFloat(n&255)/255,alpha:1)}
    func area(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat)->NSRect {NSRect(x:x,y:388-y-h,width:w,height:h)}
    func card(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat,_ col:Int) {
        ink(col).setFill()
        NSBezierPath(roundedRect:area(x,y,w,h),xRadius:r,yRadius:r).fill()
    }
    func text(_ s:String, _ x:CGFloat,_ y:CGFloat,_ maxWidth:CGFloat,_ pts:CGFloat,_ weight:NSFont.Weight, _ color:Int,_ centered:Bool=false) {
        let attr:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:pts,weight:weight),.foregroundColor:ink(color)]
        let txt=NSAttributedString(string:s,attributes:attr)
        let bounds=txt.size()
        if bounds.width>maxWidth { print("OVERFLOW",s,bounds.width,maxWidth);exit(2) }
        txt.draw(at:NSPoint(x:x+(centered ? (maxWidth-bounds.width)/2 : 0),y:388-y-bounds.height))
    }
    NSGradient(starting:ink(0xfafcff),ending:ink(0xeaf2ff))!.draw(in:area(0,0,692,388),angle:32)
    card(28,26,212,286,27,0xffffff)
    card(53,47,162,25,12.5,0xe7f1ff)
    text("ÇİFT TIKLAYIN",53,52,162,11,.bold,0x1258bc,true)
    text("Uygulamayı açın",40,268,188,14,.medium,0x465978,true)
    text("MacNTFS",272,30,195,32,.bold,0x11284b)
    text("v1.0.1",425,43,76,15,.semibold,0x445d80)
    card(515,36,148,30,15,0xdcecff)
    text(title,515,43,148,13,.semibold,0x124c9c,true)
    let steps=[("Kurulumu başlatın","Sihirbazda “Bu Mac’e Kur”u seçin."),
               ("Oturum açma izni verin","MacNTFS her oturumda otomatik açılır."),
               ("Sistem izinlerini onaylayın",silicon ? "macFUSE (local) ve yazma hizmetini açın." : "macFUSE ve yazma hizmetini etkinleştirin.")]
    for (i,step) in steps.enumerated() {
        let y=CGFloat(99+i*74)
        card(273,y,30,30,15,0x1269d4)
        text("\(i+1)",273,y+6,30,14,.bold,0xffffff,true)
        text(step.0,317,y-2,345,17,.semibold,0x122945)
        text(step.1,317,y+23,345,14,.regular,0x3d5271)
    }
    card(32,335,628,1,0,0xd0deef)
    text("Kişisel kullanım  ·  macFUSE 5.5.0 ve NTFS-3G dahildir.",33,351,444,13,.medium,0x3b526e)
    text("macOS 15.4+",561,351,110,13,.medium,0x3b526e)
    ctx.flushGraphics()
    try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"\(title)-\(scale).png"))
}
