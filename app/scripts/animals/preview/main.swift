import AppKit
import Metal
import simd

// Steps one animal through a made up turn and draws it with its own shader (preview.sh builds this).

struct Shot { var sun, moon, night, place: SIMD4<Float>; var count: Int32 }
/// WorldSky's four held moments, as a shader gets them (IslandAnimal.drawing).
let hours: [(String, SIMD4<Float>, SIMD4<Float>)] = [
    ("dawn", [-2.5, -1, 1, 0], [0.32, -10, 1, 0]), ("noon", [58, 1, 0, 0], [0.32, -20, -1, 0]),
    ("dusk", [1.2, 1, 0, 0], [0.32, -10, -1, 0]), ("night", [-32, 1, 0, 0], [0.38, 38, 1, 0]),
]
let size = SIMD2<Float>(204, 92), art: Float = 4 / 3
let columns = 153, rows = 69, zoom = 3
let device = MTLCreateSystemDefaultDevice()!, queue = device.makeCommandQueue()!
let library = try device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[1]))
let pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "draw")!)
let out = CommandLine.arguments[2], film = CommandLine.arguments.contains("--film")

/// One frame, an art pixel to a pixel, as rows of RGBA.
@MainActor func draw(_ field: [Float], _ hour: Int, home: Bool = false) -> [UInt8] {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: columns, height: rows, mipmapped: false)
    d.usage = [.shaderWrite, .shaderRead]
    let texture = device.makeTexture(descriptor: d)!
    var shot = Shot(sun: hours[hour].1, moon: hours[hour].2, night: home ? .zero : [38.67, 10, 0, 1],
                    place: [0, 0, 1, home ? 2 : 0], count: Int32(field.count))
    let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(pipeline)
    encoder.setTexture(texture, index: 0)
    encoder.setBytes(&shot, length: MemoryLayout<Shot>.stride, index: 0)
    encoder.setBuffer(device.makeBuffer(bytes: field, length: field.count * 4)!, offset: 0, index: 1)
    encoder.dispatchThreads(MTLSize(width: columns, height: rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    encoder.endEncoding(); commands.commit(); commands.waitUntilCompleted()
    var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
    texture.getBytes(&bytes, bytesPerRow: columns * 4, from: MTLRegionMake2D(0, 0, columns, rows), mipmapLevel: 0)
    return bytes
}

@MainActor func save(_ frames: [[UInt8]], across: Int, to path: String) throws {
    let gap = 2, w = across * (columns + gap), h = (frames.count + across - 1) / across * (rows + gap)
    var sheet = [UInt8](repeating: 60, count: w * h * 4)
    for (i, f) in frames.enumerated() {
        let x0 = i % across * (columns + gap), y0 = i / across * (rows + gap)
        for y in 0..<rows { for x in 0..<columns { for k in 0..<4 {
            sheet[((y0 + y) * w + x0 + x) * 4 + k] = k == 3 ? 255 : f[(y * columns + x) * 4 + k]
        } } }
    }
    let provider = CGDataProvider(data: Data(sheet) as CFData)!
    let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let context = CGContext(data: nil, width: w * zoom, height: h * zoom, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.interpolationQuality = .none
    context.draw(image, in: CGRect(x: 0, y: 0, width: w * zoom, height: h * zoom))
    try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let runner = IslandSimRunner<Animal>(size: size)
let steps: [Float] = [1.6, 4.2, 6.8, 9.4], landed: Float = 12.5, length: Float = 17.5, rate: Float = 60
var fields = [[Float]]()
for i in 0..<Int(length * rate) {
    let t = Float(i) / rate, taken = steps.filter { $0 <= t }
    runner.advance(to: Double(t), life: IslandLife(open: t, step: taken.last.map { t - $0 } ?? 1000,
                                                    landed: t >= landed ? t - landed : -1, steps: Float(taken.count)))
    fields.append(runner.field)
}
for hour in hours.indices {
    let picked = stride(from: 12, to: fields.count, by: 24).map { draw(fields[$0], hour) }
    try save(picked + [draw(Animal.settled(size: size), hour)], across: 6, to: "\(out)-\(hours[hour].0).png")
}
if film {
    try FileManager.default.createDirectory(atPath: "\(out)-film", withIntermediateDirectories: true)
    for (i, k) in stride(from: 0, to: fields.count, by: 2).enumerated() {
        try save([draw(fields[k], 3)], across: 1, to: "\(out)-film/\(String(format: "%04d", i + 1)).png")
    }
}
print("\(fields.count) steps, \(fields[0].count) numbers a field")
