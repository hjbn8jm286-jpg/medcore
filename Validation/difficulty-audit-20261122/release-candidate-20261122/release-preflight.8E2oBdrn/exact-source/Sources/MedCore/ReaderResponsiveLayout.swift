import SwiftUI
import AppKit
import ImageIO

enum ReaderResponsiveMetrics {
    static func infoHeight(_ value:CGFloat)->CGFloat {min(160,max(0,value))}
    static func pageWidth(viewport:CGFloat, zoom:Double)->CGFloat {
        max(1,min(850,max(1,viewport))) * ReaderViewportMath.zoom(zoom)
    }
}
/// Wraps controls without imposing their combined intrinsic width on the reader.
struct ReaderToolFlow: Layout {
    var spacing: CGFloat = 8
    private func rows(_ views:Subviews,width:CGFloat)->([[Int]],[CGSize]) {
        let sizes=views.map { view in view.sizeThatFits(ProposedViewSize(width:min(width,view.sizeThatFits(.unspecified).width),height:nil)) }
        var rows=[[Int]]();var row=[Int]();var used:CGFloat=0
        for i in sizes.indices {
            let w=min(width,sizes[i].width)
            if !row.isEmpty && used+spacing+w>width { rows.append(row);row=[];used=0 }
            if !row.isEmpty {used += spacing}
            row.append(i);used += w
        }
        if !row.isEmpty {rows.append(row)}
        return (rows,sizes)
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ())->CGSize {
        let width=max(1,proposal.width ?? 460)
        let (rows,sizes)=rows(subviews,width:width)
        return CGSize(width:width,height:rows.reduce(0){$0+($1.map{sizes[$0].height}.max() ?? 0)}+CGFloat(max(0,rows.count-1))*spacing)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        let (rows,sizes)=rows(subviews,width:max(1,bounds.width));var y=bounds.minY
        for row in rows {
            var x=bounds.minX
            for i in row {
                let size=sizes[i];let width=min(bounds.width,size.width)
                subviews[i].place(at:CGPoint(x:x,y:y),anchor:.topLeading,proposal:ProposedViewSize(width:width,height:size.height))
                x += width+spacing
            }
            y += (row.map{sizes[$0].height}.max() ?? 0)+spacing
        }
    }
}
@MainActor final class ReaderScrollPosition: ObservableObject {
    weak var scroll:NSScrollView?
    final class WeakAnchor {weak var view:NSView?;init(_ view:NSView){self.view=view}}
    var anchors=[Int:WeakAnchor]()
    func align(page:Int) {
        guard let anchor=anchors[page]?.view as? ReaderNativePageAnchor.Anchor, anchor.page==page,let scroll=anchor.enclosingScrollView,let document=scroll.documentView else{return}
        let rect=anchor.convert(anchor.bounds,to:document)
        let clip=scroll.contentView
        let y=min(max(0,rect.minY),max(0,document.bounds.height-clip.bounds.height))
        clip.scroll(to:CGPoint(x:clip.bounds.minX,y:y));scroll.reflectScrolledClipView(clip)
    }
    func move(to offset:CGFloat) {
        guard let scroll, let document=scroll.documentView else{return}
        let clip=scroll.contentView
        clip.scroll(to:CGPoint(x:clip.bounds.minX,y:min(max(0,offset),max(0,document.bounds.height-clip.bounds.height))))
        scroll.reflectScrolledClipView(clip)
    }
    func align(delta:CGFloat) {
        guard let scroll,let document=scroll.documentView else{return}
        let clip=scroll.contentView
        let y=min(max(0,clip.bounds.minY+delta),max(0,document.bounds.height-clip.bounds.height))
        clip.scroll(to:CGPoint(x:clip.bounds.minX,y:y));scroll.reflectScrolledClipView(clip)
    }
}
struct ReaderNativePageAnchor:NSViewRepresentable {
    let page:Int
    let position:ReaderScrollPosition
    final class Anchor:NSView {var page:Int = -1}
    func makeNSView(context:Context)->Anchor {Anchor()}
    func updateNSView(_ view:Anchor,context:Context){
        if view.page != page, position.anchors[view.page]?.view === view {position.anchors.removeValue(forKey:view.page)}
        view.page=page;position.anchors[page]=ReaderScrollPosition.WeakAnchor(view)
    }
}
struct ReaderClipWidthProbe: NSViewRepresentable {
    let zoom:Double
    let position:ReaderScrollPosition
    let onWidth:(CGFloat)->Void
    func makeNSView(context:Context)->Probe {Probe()}
    func updateNSView(_ view:Probe,context:Context) {view.zoom=zoom;view.position=position;view.onWidth=onWidth;view.attach()}
    static func dismantleNSView(_ view:Probe,coordinator:()) {view.stop()}
    final class Probe:NSView {
        var zoom=1.0
        weak var position:ReaderScrollPosition?
        var onWidth:((CGFloat)->Void)?
        private weak var clip:NSClipView?
        private var observer:NSObjectProtocol?
        private var last:CGFloat=0
        override func hitTest(_ point:NSPoint)->NSView? {nil}
        override func viewDidMoveToWindow(){super.viewDidMoveToWindow();DispatchQueue.main.async{[weak self] in self?.attach()}}
        func attach() {
            guard let scroll=enclosingScrollView else {return}
            position?.scroll=scroll
            if clip !== scroll.contentView {
                stop();clip=scroll.contentView;clip?.postsBoundsChangedNotifications=true
                observer=NotificationCenter.default.addObserver(forName:NSView.boundsDidChangeNotification,object:scroll.contentView,queue:.main){[weak self] _ in
                    MainActor.assumeIsolated {self?.measure()}
                }
            }
            measure()
        }
        private func measure() {
            guard let clip else {return}
            if zoom<=1 && abs(clip.bounds.origin.x)>0.5 {
                clip.scroll(to:CGPoint(x:0,y:clip.bounds.origin.y));clip.enclosingScrollView?.reflectScrolledClipView(clip)
            }
            let width=clip.bounds.width
            guard width>0,abs(width-last)>0.5 else{return}
            last=width;let callback=onWidth
            DispatchQueue.main.async{callback?(width)}
        }
        func stop(){if let observer {NotificationCenter.default.removeObserver(observer)};observer=nil;clip=nil}
        isolated deinit {if let observer {NotificationCenter.default.removeObserver(observer)}}
    }
}
@MainActor func checkResponsiveReaderLayout() throws {
    struct Failure:Error{}
    let text=String(repeating:"这是隔离正文，用于验证左右拉拽后自动重排，不包含真实教材。",count:30)
    let tv=NSTextView();tv.isEditable=false;tv.isSelectable=true;tv.font = .systemFont(ofSize:18);tv.string=text
    tv.textContainerInset = .zero;tv.textContainer?.lineFragmentPadding=0
    guard let manager=tv.layoutManager,let container=tv.textContainer else {throw Failure()}
    var heights=[CGFloat]()
    for width:CGFloat in [900,460,280,460,900] {
        let page=ReaderResponsiveMetrics.pageWidth(viewport:width,zoom:1)
        guard page<=width, page>0 else{throw Failure()}
        tv.frame=CGRect(x:0,y:0,width:max(1,page-40),height:1200)
        container.widthTracksTextView=false
        container.containerSize=CGSize(width:max(1,page-40),height:.greatestFiniteMagnitude)
        manager.invalidateLayout(forCharacterRange:NSRange(location:0,length:(text as NSString).length),actualCharacterRange:nil)
        manager.ensureLayout(for:container)
        let used=manager.usedRect(for:container)
        guard used.width<=page-40+1 else {throw Failure()}
        heights.append(used.height)
    }
    guard ReaderResponsiveMetrics.infoHeight(-50)==0, ReaderResponsiveMetrics.infoHeight(300)==160,
          heights[1]>heights[0],heights[2]>heights[1],heights[1]==heights[3],
          ReaderResponsiveMetrics.pageWidth(viewport:460,zoom:2)==920 else {throw Failure()}
    tv.setSelectedRange(NSRange(location:0,length:4))
    guard tv.selectedRange().length==4 else{throw Failure()}
    print("Responsive reader: actual NSTextView reflow 900→460→280→460→900, 100% fits and selection retained; zoom200% width920 supports horizontal scroll")
}

@MainActor enum ReaderImageCache {
    private static let cache=NSCache<NSURL,NSImage>()
    private static var ratios=[URL:CGFloat]()
    private struct Decoded: @unchecked Sendable {let image:CGImage}
    static func ratio(_ url:URL)->CGFloat {
        if let ratio=ratios[url]{return ratio}
        guard let file=try? FileHandle(forReadingFrom:url) else{return 1}
        defer {try? file.close()}
        guard let header=try? file.read(upToCount:24),header.count==24 else{return 1}
        func integer(_ offset:Int)->UInt32 {header[offset..<offset+4].reduce(0){($0<<8)|UInt32($1)}}
        let w=integer(16),h=integer(20)
        let ratio = w>0 && h>0 ? CGFloat(w)/CGFloat(h):1
        ratios[url]=ratio;return ratio
    }
    static func image(at url:URL) async->NSImage? {
        cache.totalCostLimit=96*1024*1024;cache.countLimit=24
        if let existing=cache.object(forKey:url as NSURL){return existing}
        let result=await Task.detached(priority:.userInitiated) { () -> Decoded? in
            guard !Task.isCancelled,
                  let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:2200,
                    kCGImageSourceShouldCacheImmediately:true
                  ] as CFDictionary) else{return nil}
            return Decoded(image:image)
        }.value
        guard let result,!Task.isCancelled else{return nil}
        let image=NSImage(cgImage:result.image,size:NSSize(width:result.image.width,height:result.image.height))
        cache.setObject(image,forKey:url as NSURL,cost:result.image.width*result.image.height*4)
        return image
    }
}
struct ReaderFigureImage: View {
    let url:URL
    let caption:String
    let width:CGFloat
    @State private var image:NSImage?
    var body:some View {
        Group {
            if let image {Image(nsImage:image).resizable().scaledToFit()}
            else {ProgressView().controlSize(.small)}
        }.frame(width:width,height:width/ReaderImageCache.ratio(url))
            .accessibilityLabel(caption)
            .task(id:url){image=await ReaderImageCache.image(at:url)}
    }
}
