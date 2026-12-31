import AppKit
import CoreText

// Copies an Icon Composer document and changes it for builds made with a version tag: the artwork turns gray, with the
// tag in lime under it. The gray already sets these builds apart, so a leading "dev." is left off for larger text.

let arguments = CommandLine.arguments
guard arguments.count == 4, !arguments[3].isEmpty else {
    FileHandle.standardError.write(Data("usage: tag-app-icon.swift <source.icon> <output.icon> <tag>\n".utf8))
    exit(1)
}
let source = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2])
let tag = arguments[3].uppercased()
let label = tag.hasPrefix("DEV.") && tag.count > 4 ? String(tag.dropFirst(4)) : tag

let canvas: CGFloat = 1024
let labelCentre: CGFloat = 825
let labelSize: CGFloat = 185
let widestLabel: CGFloat = 840
let artworkScale = 0.78
let artworkOffset = -100.0

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

/// The gray a layer's own colour turns into. The power spreads the grays apart, so the shapes stay as distinct.
func gray(ofLayerImage name: String) throws -> String {
    let image = source.appendingPathComponent("Assets/\(name)")
    let text = try String(contentsOf: image, encoding: .utf8)
    guard let match = text.firstMatch(of: #/(?:fill|stroke)="\#([0-9A-Fa-f]{6})"/#), let colour = Int(match.1, radix: 16) else {
        fail("No fill colour in \(image.path)")
    }
    let red = Double(colour >> 16 & 255), green = Double(colour >> 8 & 255), blue = Double(colour & 255)
    let luma = (0.2126 * red + 0.7152 * green + 0.0722 * blue) / 255
    return String(format: "gray:%.5f,1.00000", pow(luma, 1.6))
}

func labelPath() -> CGPath {
    let text = NSAttributedString(string: label, attributes: [
        .font: NSFont.systemFont(ofSize: labelSize, weight: .heavy),
        .kern: 7,
    ])
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as! [CTRun] {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        let font = attributes[kCTFontAttributeName] as! CTFont
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        CTRunGetPositions(run, CFRange(), &positions)
        for (glyph, position) in zip(glyphs, positions) {
            if let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                path.addPath(outline, transform: CGAffineTransform(translationX: position.x, y: position.y))
            }
        }
    }
    return path
}

func svgData(_ path: CGPath) -> String {
    func text(_ point: CGPoint) -> String {
        String(format: "%.2f %.2f", point.x, point.y)
    }
    var data = ""
    path.applyWithBlock { pointer in
        let points = pointer.pointee.points
        switch pointer.pointee.type {
        case .moveToPoint: data += "M\(text(points[0]))"
        case .addLineToPoint: data += "L\(text(points[0]))"
        case .addQuadCurveToPoint: data += "Q\(text(points[0])) \(text(points[1]))"
        case .addCurveToPoint: data += "C\(text(points[0])) \(text(points[1])) \(text(points[2]))"
        case .closeSubpath: data += "Z"
        @unknown default: fail("Unknown path element in the label")
        }
    }
    return data
}

let outline = labelPath()
let bounds = outline.boundingBoxOfPath
let shrink = min(1, widestLabel / bounds.width)
var placement = CGAffineTransform(translationX: canvas / 2, y: labelCentre)
    .scaledBy(x: shrink, y: -shrink)
    .translatedBy(x: -bounds.midX, y: -bounds.midY)
guard let letters = outline.copy(using: &placement) else {
    fail("Could not place the label")
}
let labelImage = """
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <path fill="#CDDC28" d="\(svgData(letters))"/>
</svg>

"""

let document = source.appendingPathComponent("icon.json")
guard var icon = try JSONSerialization.jsonObject(with: Data(contentsOf: document)) as? [String: Any],
      var groups = icon["groups"] as? [[String: Any]], !groups.isEmpty
else {
    fail("No groups in \(document.path)")
}
for group in groups.indices {
    guard var layers = groups[group]["layers"] as? [[String: Any]] else {
        fail("A group in \(document.path) has no layers")
    }
    for layer in layers.indices {
        guard let image = layers[layer]["image-name"] as? String else {
            fail("A layer in \(document.path) has no image")
        }
        let position = layers[layer]["position"] as? [String: Any]
        let scale = (position?["scale"] as? NSNumber)?.doubleValue ?? 1
        let offset = (position?["translation-in-points"] as? [NSNumber])?.map(\.doubleValue) ?? [0, 0]
        layers[layer]["position"] = [
            "scale": scale * artworkScale,
            "translation-in-points": [offset[0] * artworkScale, offset[1] * artworkScale + artworkOffset],
        ] as [String: Any]
        let specializations = layers[layer]["fill-specializations"] as? [[String: Any]] ?? []
        let fill = ["value": ["solid": try gray(ofLayerImage: image)]] as [String: Any]
        layers[layer]["fill-specializations"] = [fill] + specializations.filter { $0["appearance"] != nil }
    }
    groups[group]["layers"] = layers
}
// The system lights each group as one piece of glass, so the label needs its own to leave the artwork's shading alone.
// An icon can have four groups. The back two, the cross and the square, share a row and don't overlap, so they can
// share one.
if groups.count == 4 {
    let back = groups.removeLast()
    groups[2]["layers"] = (groups[2]["layers"] as? [[String: Any]] ?? []) + (back["layers"] as? [[String: Any]] ?? [])
}
var labelGroup = groups[0]
labelGroup["name"] = "Label"
labelGroup["translucency"] = ["enabled": false, "value": 0.4] as [String: Any]
labelGroup["layers"] = [[
    "name": "label",
    "image-name": "label.svg",
    "fill-specializations": [["appearance": "tinted", "value": "system-light"]],
] as [String: Any]]
groups.insert(labelGroup, at: 0)
icon["groups"] = groups

try? FileManager.default.removeItem(at: output)
try FileManager.default.copyItem(at: source, to: output)
try JSONSerialization.data(withJSONObject: icon, options: [.prettyPrinted, .sortedKeys])
    .write(to: output.appendingPathComponent("icon.json"))
try Data(labelImage.utf8).write(to: output.appendingPathComponent("Assets/label.svg"))
