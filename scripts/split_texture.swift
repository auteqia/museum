// Découpe une image PNG trop grande pour la 3DS (> 1024 px) en morceaux de
// 1024x1024 max, nommés <nom>_part_<ligne>_<colonne>.png (à partir de 1).
// states/room.lua recolle ces morceaux automatiquement au chargement.
//
// Usage : swift scripts/split_texture.swift <image.png> [taille_max]
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: split_texture.swift <image.png> [max]\n".data(using: .utf8)!)
    exit(2)
}
let path = args[1]
let maxSize = args.count >= 3 ? Int(args[2])! : 1024

let url = URL(fileURLWithPath: path)
guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write("impossible de lire \(path)\n".data(using: .utf8)!)
    exit(1)
}

let base = path.hasSuffix(".png") ? String(path.dropLast(4)) : path
let rows = (image.height + maxSize - 1) / maxSize
let cols = (image.width + maxSize - 1) / maxSize

for r in 0..<rows {
    for c in 0..<cols {
        let rect = CGRect(x: c * maxSize, y: r * maxSize,
                          width: min(maxSize, image.width - c * maxSize),
                          height: min(maxSize, image.height - r * maxSize))
        guard let part = image.cropping(to: rect) else { exit(1) }
        let outURL = URL(fileURLWithPath: "\(base)_part_\(r + 1)_\(c + 1).png")
        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
        CGImageDestinationAddImage(dest, part, nil)
        if !CGImageDestinationFinalize(dest) { exit(1) }
        print(outURL.path)
    }
}
