// Writes GoogleChatSwiftUI/AppIcon.icon from the Google Chat logo, recoloured the
// way Swiftcord's own icon is: in light mode a white glass glyph over an orange
// plate, in dark mode the orange moves into the glyph over the system's dark
// plate. The smile is cut clean through, as Swiftcord's eyes are.
//
//   swiftc -O logo.swift -o logo && ./logo <dir containing AppIcon.icon>
//
// Geometry is the logo's own (Wikimedia, Google_Chat_Logo_05.2026.svg, a 192pt
// canvas), converted to absolute commands by hand and scaled 4x onto the 1024pt
// icon grid. See README.md for the .icon format notes this relies on.
import CoreGraphics
import Foundation

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

// Read out of Swiftcord.app's Assets.car (its Gradient-1): Display P3, and the
// same ramp serves as the light plate and as the dark-mode glyph fill. Without
// an explicit dark fill the system derives one from the light colours, which
// comes out a muddy gold.
let orangeTop = "display-p3:1.00000,0.65700,0.35000,1.00000"
let orangeBottom = "display-p3:1.00000,0.47500,0.00000,1.00000"
let backOpacity = 0.55    // the pill behind: deeper cream in light, dim orange in dark

// MARK: - The logo, in its 192pt space

// The speech bubble. The original's one SVG arc (the 6pt turn at the bottom of
// the tail) is a quad through the intersection of its two tangents.
let bubble: CGPath = {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 133, y: 48))
    p.addCurve(to: CGPoint(x: 184, y: 99),
               control1: CGPoint(x: 161.167, y: 48), control2: CGPoint(x: 184, y: 70.834))
    p.addCurve(to: CGPoint(x: 133, y: 150),
               control1: CGPoint(x: 184, y: 127.167), control2: CGPoint(x: 161.167, y: 150))
    p.addLine(to: CGPoint(x: 96.624, y: 150))
    p.addLine(to: CGPoint(x: 61.767, y: 173.064))
    p.addCurve(to: CGPoint(x: 54.395, y: 176.984),
               control1: CGPoint(x: 57.907, y: 175.608), control2: CGPoint(x: 55.978, y: 176.88))
    p.addQuadCurve(to: CGPoint(x: 48.783, y: 173.962), control: CGPoint(x: 50.64, y: 177.23))
    p.addCurve(to: CGPoint(x: 48, y: 165.649),
               control1: CGPoint(x: 48, y: 172.583), control2: CGPoint(x: 48, y: 170.271))
    p.addLine(to: CGPoint(x: 48, y: 148.81))
    p.addCurve(to: CGPoint(x: 8, y: 99),
               control1: CGPoint(x: 25.121, y: 143.78), control2: CGPoint(x: 8, y: 123.39))
    p.addCurve(to: CGPoint(x: 59, y: 48),
               control1: CGPoint(x: 8, y: 70.834), control2: CGPoint(x: 30.834, y: 48))
    p.closeSubpath()
    return p
}()

// The pill the bubble sits in front of.
let pill = CGPath(roundedRect: CGRect(x: 16, y: 28, width: 160, height: 96),
                  cornerWidth: 48, cornerHeight: 48, transform: nil)

// The smile: a 12pt round-capped stroke, outlined so it can be cut out.
let smile: CGPath = {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 62, y: 94))
    p.addCurve(to: CGPoint(x: 96, y: 112),
               control1: CGPoint(x: 62, y: 94), control2: CGPoint(x: 70.84, y: 112))
    p.addCurve(to: CGPoint(x: 130, y: 94.818),
               control1: CGPoint(x: 121.16, y: 112), control2: CGPoint(x: 130, y: 94.818))
    return p.copy(strokingWithWidth: 12, lineCap: .round, lineJoin: .round, miterLimit: 10)
}()

// MARK: - Onto the icon grid

// Glyph bounds are x 8…184, y 28…177; centre that on the 1024 canvas at 4x.
var place = CGAffineTransform(translationX: 512 - 96 * 4, y: 512 - 102.5 * 4)
    .scaledBy(x: 4, y: 4)

let front = bubble.subtracting(smile).copy(using: &place)!
let back = pill.subtracting(bubble.union(smile)).copy(using: &place)!

func svgPath(_ path: CGPath) -> String {
    var d = ""
    path.applyWithBlock { e in
        let p = e.pointee.points
        func at(_ i: Int) -> String { String(format: "%.2f %.2f", p[i].x, p[i].y) }
        switch e.pointee.type {
        case .moveToPoint:         d += "M \(at(0)) "
        case .addLineToPoint:      d += "L \(at(0)) "
        case .addQuadCurveToPoint: d += "Q \(at(0)) \(at(1)) "
        case .addCurveToPoint:     d += "C \(at(0)) \(at(1)) \(at(2)) "
        case .closeSubpath:        d += "Z "
        @unknown default:          break
        }
    }
    return d.trimmingCharacters(in: .whitespaces)
}

func svg(_ path: CGPath, fill: String) -> String {
    """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
      <path d="\(svgPath(path))" fill="\(fill)" fill-rule="evenodd"/>
    </svg>

    """
}

// MARK: - The document

let dir = out + "/AppIcon.icon"
try? FileManager.default.removeItem(atPath: dir)
try FileManager.default.createDirectory(atPath: dir + "/Assets",
                                        withIntermediateDirectories: true)
try svg(front, fill: "#FFFFFF").write(toFile: dir + "/Assets/Front.svg",
                                  atomically: true, encoding: .utf8)
try svg(back, fill: "#FFFFFF").write(toFile: dir + "/Assets/Back.svg",
                                     atomically: true, encoding: .utf8)

// The system insets layer artwork by 824/1024; undo that so it lands as drawn.
let inset = 1024.0 / 824.0
// Swiftcord's ramp runs top to 70% of the way down; at the document level the
// orientation is ignored (see README), but on a layer fill it is honoured.
let darkGlyphFill: [String: Any] = [
    "appearance": "dark",
    "value": ["linear-gradient": [orangeTop, orangeBottom],
              "orientation": ["start": ["x": 0.5, "y": 0.0],
                              "stop": ["x": 0.5, "y": 0.7]]],
]
func group(_ name: String, glass: Bool, opacity: Double? = nil) -> [String: Any] {
    var layer: [String: Any] = [
        "blend-mode": "normal", "glass": glass, "hidden": false,
        "image-name": "\(name).svg", "name": name,
        "position": ["scale": inset, "translation-in-points": [0, 0]],
        // light keeps the artwork's own white; dark gets the orange
        "fill-specializations": [darkGlyphFill],
    ]
    if let opacity { layer["opacity"] = opacity }
    return [
        "layers": [layer],
        "lighting": "individual",
        "shadow": ["kind": "neutral", "opacity": 0.5],
        "specular": true,
        "translucency": ["enabled": true, "value": 0.5],
    ]
}

let doc: [String: Any] = [
    "fill": ["linear-gradient": [orangeTop, orangeBottom]],   // dark uses the system plate
    "groups": [group("Front", glass: true),                         // front to back
               group("Back", glass: false, opacity: backOpacity)],
    "supported-platforms": ["circles": ["watchOS"], "squares": "shared"],
]
try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
    .write(to: URL(fileURLWithPath: dir + "/icon.json"))
print("wrote \(dir)")
