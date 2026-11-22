import AppKit
import Foundation
let output = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
let palettes:[(String,String,String,String)] = [
("Jade","073F3B","209E80","B8F4CC"),("Ink","131A29","46526C","D5DEEF"),("Seal","721B25","CA4849","FFE2B2"),("Indigo","19165B","6356B9","D7DBFF"),
("Ivory","B8A995","F6EFDD","FFFFFF"),("Silver","626C7C","C7D1E0","FFFFFF"),("Silk","663651","BD7895","FFDBE7"),("Frost","86A5BF","E6F2FC","FFFFFF"),
("Folio","664D32","AF8F5D","FFE8B3"),("Meridian","17405A","3593AC","B3F3F1"),("Academy","243C57","56718F","E5D0A2"),("Shanhai","144A51","548A8C","E0E9C6")]
func color(_ hex:String)->NSColor {let n=UInt32(hex,radix:16)!;return NSColor(srgbRed:CGFloat((n>>16)&255)/255,green:CGFloat((n>>8)&255)/255,blue:CGFloat(n&255)/255,alpha:1)}
func fill(_ path:NSBezierPath,_ c:NSColor){c.setFill();path.fill()}
func png(_ image:NSImage,_ url:URL)throws {let rep=NSBitmapImageRep(data:image.tiffRepresentation!)!;try rep.representation(using:.png,properties:[:])!.write(to:url)}
var rendered:[NSImage]=[]
for (index,p) in palettes.enumerated() {
 let image=NSImage(size:NSSize(width:1024,height:1024)); image.lockFocus()
 NSColor.clear.setFill();NSRect(x:0,y:0,width:1024,height:1024).fill()
 let tile=NSBezierPath(roundedRect:NSRect(x:60,y:60,width:904,height:904),xRadius:202,yRadius:202)
 NSGraphicsContext.saveGraphicsState();let shadow=NSShadow();shadow.shadowColor=NSColor.black.withAlphaComponent(0.35);shadow.shadowBlurRadius=24;shadow.shadowOffset=NSSize(width:0,height:-14);shadow.set()
 fill(tile,color(p.1));NSGraphicsContext.restoreGraphicsState()
 NSGradient(starting:color(p.2),ending:color(p.1))!.draw(in:tile,angle:-65)
 NSGraphicsContext.saveGraphicsState();tile.addClip()
 // Inset rim, soft upper light, and theme-specific engraved geometry.
 let rim=NSBezierPath(roundedRect:NSRect(x:77,y:77,width:870,height:870),xRadius:187,yRadius:187);rim.lineWidth=3;color(p.3).withAlphaComponent(0.36).setStroke();rim.stroke()
 let glow=NSBezierPath(ovalIn:NSRect(x:80,y:570,width:850,height:550));fill(glow,NSColor.white.withAlphaComponent(0.10))
 let motif=NSBezierPath();motif.lineWidth=3
 switch index % 4 {
 case 0:
  for r in stride(from:CGFloat(260),through:430,by:55){motif.appendOval(in:NSRect(x:512-r,y:512-r,width:2*r,height:2*r))}
 case 1:
  for x in stride(from:CGFloat(160),through:880,by:90){motif.move(to:NSPoint(x:x,y:100));motif.line(to:NSPoint(x:x-180,y:930))}
 case 2:
  for y in stride(from:CGFloat(180),through:840,by:95){motif.move(to:NSPoint(x:100,y:y));motif.curve(to:NSPoint(x:920,y:y+30),controlPoint1:NSPoint(x:330,y:y+100),controlPoint2:NSPoint(x:650,y:y-80))}
 default:
  for r in stride(from:CGFloat(180),through:420,by:70){motif.move(to:NSPoint(x:512-r,y:512));motif.line(to:NSPoint(x:512,y:512+r));motif.line(to:NSPoint(x:512+r,y:512));motif.line(to:NSPoint(x:512,y:512-r));motif.close()}
 }
 color(p.3).withAlphaComponent(0.12).setStroke();motif.stroke();NSGraphicsContext.restoreGraphicsState()
 // Sculpted T: bevel extrusion under a broad crossbar and tapered stem.
 let t=NSBezierPath();t.move(to:NSPoint(x:242,y:714));t.curve(to:NSPoint(x:794,y:757),controlPoint1:NSPoint(x:430,y:684),controlPoint2:NSPoint(x:633,y:689));t.line(to:NSPoint(x:756,y:626));t.curve(to:NSPoint(x:585,y:611),controlPoint1:NSPoint(x:688,y:607),controlPoint2:NSPoint(x:650,y:609));t.line(to:NSPoint(x:533,y:251));t.line(to:NSPoint(x:415,y:198));t.line(to:NSPoint(x:461,y:608));t.curve(to:NSPoint(x:220,y:590),controlPoint1:NSPoint(x:358,y:624),controlPoint2:NSPoint(x:285,y:637));t.close()
 let extrusion=t.copy() as! NSBezierPath;let transform=AffineTransform(translationByX:12,byY:-21);extrusion.transform(using:transform);fill(extrusion,color(p.1).blended(withFraction:0.35,of:.black)!)
 NSGraphicsContext.saveGraphicsState();let ts=NSShadow();ts.shadowColor=NSColor.black.withAlphaComponent(0.34);ts.shadowBlurRadius=22;ts.shadowOffset=NSSize(width:0,height:-12);ts.set();fill(t,color(p.3));NSGraphicsContext.restoreGraphicsState()
 NSGradient(starting:color(p.3),ending:color(p.2).blended(withFraction:0.33,of:.white)!)!.draw(in:t,angle:-80)
 t.lineWidth=3;NSColor.white.withAlphaComponent(0.55).setStroke();t.stroke()
 let sheen=NSBezierPath();sheen.move(to:NSPoint(x:269,y:704));sheen.curve(to:NSPoint(x:760,y:731),controlPoint1:NSPoint(x:460,y:675),controlPoint2:NSPoint(x:620,y:691));sheen.lineWidth=5;NSColor.white.withAlphaComponent(0.65).setStroke();sheen.stroke()
 // Tiny literal CM engraving, deliberately subordinate to the main T.
 let badge=NSBezierPath(roundedRect:NSRect(x:781,y:142,width:86,height:52),xRadius:15,yRadius:15);fill(badge,NSColor.black.withAlphaComponent(0.12))
 ("CM" as NSString).draw(at:NSPoint(x:796,y:153),withAttributes:[.font:NSFont.systemFont(ofSize:27,weight:.semibold),.foregroundColor:color(p.3)])
 image.unlockFocus(); try png(image,output.appendingPathComponent(p.0+".png")); rendered.append(image)
}
let sheet=NSImage(size:NSSize(width:1200,height:990));sheet.lockFocus();NSColor(calibratedWhite:0.12,alpha:1).setFill();NSRect(x:0,y:0,width:1200,height:990).fill()
for (i,img) in rendered.enumerated(){let x=CGFloat(i%4)*300,y=CGFloat(2-i/4)*330;img.draw(in:NSRect(x:x+20,y:y+45,width:260,height:260));(palettes[i].0 as NSString).draw(at:NSPoint(x:x+110,y:y+15),withAttributes:[.font:NSFont.systemFont(ofSize:18),.foregroundColor:NSColor.white])}
sheet.unlockFocus();try png(sheet,output.appendingPathComponent("ContactSheet.png"))
print("Generated twelve 1024px deterministic vector T/CM icons and contact sheet")
