// 1024×1024 앱 아이콘 PNG를 그린다.
// 사용법: swift scripts/make-icon.swift <출력.png>
import AppKit

let output = CommandLine.arguments.dropFirst().first ?? "AppIcon-1024.png"
let size: CGFloat = 1024

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
) else { fatalError("bitmap") }

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS 아이콘 격자: 1024 캔버스 안에 824 크기의 둥근 사각형
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

// 그림자
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.28).cgColor)
color(0x14A89A).setFill()
tilePath.fill()
ctx.restoreGState()

// 배경 그라데이션 (위 청록 → 아래 초록)
NSGradient(colors: [color(0x1CB5C9), color(0x2FC28E), color(0x86D95B)])!
    .draw(in: tilePath, angle: -90)

// 위쪽 은은한 하이라이트
ctx.saveGState()
tilePath.addClip()
NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
    .draw(in: CGRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
ctx.restoreGState()

let center = CGPoint(x: 512, y: 500)
let radius: CGFloat = 250
let lineWidth: CGFloat = 70

// 링 바탕 (아래가 열린 270°)
let track = NSBezierPath()
track.appendArc(withCenter: center, radius: radius, startAngle: 225, endAngle: -45, clockwise: true)
track.lineWidth = lineWidth
track.lineCapStyle = .round
NSColor.white.withAlphaComponent(0.3).setStroke()
track.stroke()

// 링 진행 부분 (비워진 공간)
let progress = NSBezierPath()
progress.appendArc(withCenter: center, radius: radius, startAngle: 225, endAngle: 30, clockwise: true)
progress.lineWidth = lineWidth
progress.lineCapStyle = .round
NSColor.white.setStroke()
progress.stroke()

// 가운데 반짝임 (네 갈래 별)
func sparkle(center c: CGPoint, radius r: CGFloat, waist w: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    let points = (0..<8).map { i -> CGPoint in
        let angle = CGFloat(i) * .pi / 4 + .pi / 2
        let length = i.isMultiple(of: 2) ? r : w
        return CGPoint(x: c.x + cos(angle) * length, y: c.y + sin(angle) * length)
    }
    path.move(to: points[0])
    for i in 0..<8 {
        let next = points[(i + 1) % 8]
        // 안쪽으로 휘는 곡선으로 부드러운 별 모양
        let control = CGPoint(x: (points[i].x + next.x) / 2 * 0.6 + c.x * 0.4,
                              y: (points[i].y + next.y) / 2 * 0.6 + c.y * 0.4)
        path.curve(to: next, controlPoint1: control, controlPoint2: control)
    }
    path.close()
    return path
}

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: NSColor.black.withAlphaComponent(0.12).cgColor)
NSColor.white.setFill()
sparkle(center: center, radius: 150, waist: 38).fill()
sparkle(center: CGPoint(x: 612, y: 602), radius: 46, waist: 12).fill()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("png") }
try png.write(to: URL(fileURLWithPath: output))
print("그림: \(output)")
