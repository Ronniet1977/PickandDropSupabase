import AppKit
for (key, title, detail, color) in [
    ("pickup","Pickup ticket","P-134  •  19.50 tons",NSColor.systemBlue),
    ("delivery","Delivery ticket","D-134  •  19.45 tons",NSColor.systemGreen),
    ("receipt","Fuel receipt","F-134  •  $65.50",NSColor.systemOrange)
] {
    let b=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:960,pixelsHigh:640,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:b)
    NSColor.white.setFill()
    NSRect(x:0,y:0,width:960,height:640).fill()
    color.setFill()
    NSRect(x:0,y:510,width:960,height:130).fill()
    func line(_ value:String,_ y:Int,_ size:CGFloat,_ color:NSColor = .black){
        (value as NSString).draw(at:NSPoint(x:48,y:y),withAttributes:[.font:NSFont.boldSystemFont(ofSize:size),.foregroundColor:color])
    }
    line("PICK & DROP    /    STAGING",548,39)
    line(title,360,76)
    line(detail,246,52)
    line("BUILD 134    •    SYNTHETIC TEST ONLY",96,32)
    line("Not a business record",46,24)
    NSGraphicsContext.current=nil
    try b.representation(using:.jpeg,properties:[.compressionFactor:0.91])!.write(to:URL(fileURLWithPath:key+".jpg"))
}
