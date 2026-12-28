// Turns icons.txt into the symbol assets the app uses. Run from the repo:
//   swift scripts/icons/make-icons.swift [preview.png]
import AppKit

let grid = 24.0, stroke = 2.0
/// An SF Symbol template's three sizes. Capitals are 70.46 tall on each
/// baseline. Form rows and toolbars ask for the large one, and draw nothing
/// when it's missing.
struct Size { let name: String, baseline: Double, scale: Double }
let sizes = [Size(name: "S", baseline: 696, scale: 3.95), Size(name: "M", baseline: 1126, scale: 5), Size(name: "L", baseline: 1556, scale: 6.4)]
let capitals = 70.459, center = 1449.0

func path(_ text: String) -> CGPath {
    let words = text.split(separator: " ").map(String.init)
    var i = 0
    func n() -> Double { i += 1; return Double(words[i - 1])! }
    func p() -> CGPoint { let x = n(); return CGPoint(x: x, y: n()) }
    let lines = CGMutablePath(), dots = CGMutablePath()
    while i < words.count {
        i += 1
        switch words[i - 1] {
        case "M": lines.move(to: p())
        case "L": lines.addLine(to: p())
        case "C": let a = p(), b = p(); lines.addCurve(to: p(), control1: a, control2: b)
        case "Z": lines.closeSubpath()
        case "O": let c = p(), r = n(); lines.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        case "D": let c = p(), r = n(); dots.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        case "R": let o = p(), w = n(), h = n(), r = n(); lines.addRoundedRect(in: CGRect(x: o.x, y: o.y, width: w, height: h), cornerWidth: r, cornerHeight: r)
        case "A":
            let c = p(), r = n(), from = n() * .pi / 180, to = n() * .pi / 180
            let arc = CGMutablePath(); arc.addArc(center: c, radius: r, startAngle: from, endAngle: to, clockwise: false); lines.addPath(arc)
        default: fatalError("Unknown command \(words[i - 1])")
        }
    }
    let outline = lines.copy(strokingWithWidth: stroke, lineCap: .round, lineJoin: .round, miterLimit: 4)
    return (dots.isEmpty ? outline : outline.union(dots)).normalized()
}

func svg(_ path: CGPath, _ size: Size) -> String {
    let scale = size.scale, middle = size.baseline - capitals / 2
    var out = ""
    func f(_ p: CGPoint) -> String {
        String(format: "%.2f %.2f", center + (p.x - grid / 2) * scale, middle + (p.y - grid / 2) * scale)
    }
    path.applyWithBlock { e in
        let p = e.pointee.points
        switch e.pointee.type {
        case .moveToPoint: out += "M\(f(p[0]))"
        case .addLineToPoint: out += "L\(f(p[0]))"
        case .addQuadCurveToPoint: out += "Q\(f(p[0])) \(f(p[1]))"
        case .addCurveToPoint: out += "C\(f(p[0])) \(f(p[1])) \(f(p[2]))"
        case .closeSubpath: out += "Z"
        @unknown default: break
        }
    }
    return out
}

let icons = try String(contentsOfFile: "scripts/icons/icons.txt", encoding: .utf8).split(separator: "\n")
    .filter { !$0.hasPrefix("#") }.map { $0.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
let folder = URL(fileURLWithPath: "Shared/Icons.xcassets")
try? FileManager.default.removeItem(at: folder)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let info = #""info" : { "author" : "xcode", "version" : 1 }"#
try "{ \(info) }\n".write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

for icon in icons {
    let base = path(icon[1]), accent = path(icon[2])
    let box = base.union(accent).boundingBoxOfPath
    let guides = sizes.map { size in
        let left = center + (box.minX - 1.8 - grid / 2) * size.scale, right = center + (box.maxX + 1.8 - grid / 2) * size.scale
        let line = size.baseline, top = line - capitals
        return """
          <line id="Baseline-\(size.name)" x1="263" x2="3036" y1="\(line)" y2="\(line)" style="stroke:#27AAE1;stroke-width:0.5"/>
          <line id="Capline-\(size.name)" x1="263" x2="3036" y1="\(top)" y2="\(top)" style="stroke:#27AAE1;stroke-width:0.5"/>
          <line id="left-margin-Regular-\(size.name)" x1="\(left)" x2="\(left)" y1="\(top - 25)" y2="\(line + 25)" style="stroke:#00AEEF;stroke-width:0.5"/>
          <line id="right-margin-Regular-\(size.name)" x1="\(right)" x2="\(right)" y1="\(top - 25)" y2="\(line + 25)" style="stroke:#00AEEF;stroke-width:0.5"/>
        """
    }.joined(separator: "\n")
    let glyphs = sizes.map { size in
        """
          <g id="Regular-\(size.name)">
           <path class="monochrome-0 multicolor-0:tintColor hierarchical-0:primary SFSymbolsPreviewWireframe" d="\(svg(base, size))"/>
           <path class="monochrome-1 multicolor-1:tintColor hierarchical-1:secondary SFSymbolsPreviewWireframe" d="\(svg(accent, size))"/>
          </g>
        """
    }.joined(separator: "\n")
    let text = """
    <?xml version="1.0" encoding="UTF-8"?>
    <svg version="1.1" xmlns="http://www.w3.org/2000/svg" width="3300" height="2200">
     <g id="Notes">
      <rect id="artboard" x="0" y="0" width="3300" height="2200" style="fill:white;opacity:1"/>
      <text id="template-version" x="3036" y="1933" style="font-size:13;text-anchor:end">Template v.3.0</text>
     </g>
     <g id="Guides">
    \(guides)
     </g>
     <g id="Symbols">
    \(glyphs)
     </g>
    </svg>

    """
    let set = folder.appendingPathComponent("\(icon[0]).symbolset")
    try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    try text.write(to: set.appendingPathComponent("\(icon[0]).svg"), atomically: true, encoding: .utf8)
    try "{ \(info), \"symbols\" : [ { \"filename\" : \"\(icon[0]).svg\", \"idiom\" : \"universal\" } ] }\n"
        .write(to: set.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}
print("\(icons.count) icons")

if CommandLine.arguments.count > 1 {
    let columns = 11, cell = 150.0, rows = (icons.count + columns - 1) / columns
    let image = NSImage(size: NSSize(width: Double(columns) * cell, height: Double(rows) * cell), flipped: true) { rect in
        let c = NSGraphicsContext.current!.cgContext
        c.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1)); c.fill(rect)
        for (i, icon) in icons.enumerated() {
            let x = Double(i % columns) * cell, y = Double(i / columns) * cell
            for (size, dx, dy) in [(84.0, 14.0, 14.0), (22.0, 112.0, 76.0)] {
                c.saveGState(); c.translateBy(x: x + dx, y: y + dy); c.scaleBy(x: size / grid, y: size / grid)
                c.setFillColor(.white); c.addPath(path(icon[1])); c.fillPath()
                c.setFillColor(CGColor(red: 1, green: 0.58, blue: 0.24, alpha: 1)); c.addPath(path(icon[2])); c.fillPath()
                c.restoreGState()
            }
            (icon[0] as NSString).draw(at: NSPoint(x: x + 14, y: y + 112), withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.gray])
        }
        return true
    }
    let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
