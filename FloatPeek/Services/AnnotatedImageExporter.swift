import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

enum AnnotatedImageExportError: Error {
    case renderFailed
    case encodeFailed
}

/// 注釈を焼き込んだ画像の生成、クリップボードへのコピー、別名保存
enum AnnotatedImageExporter {
    static let editedSuffix = "-edited"

    /// 元画像と同じピクセルサイズで注釈入りの画像を描画する
    @MainActor
    static func render(image: CGImage, annotations: [Annotation], metrics: AnnotationMetrics) -> CGImage? {
        let width = image.width
        let height = image.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        // 左上原点・y 下向きにそろえ、画面表示と同じ描画処理を使う
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        AnnotationRenderer.draw(
            image: image,
            annotations: annotations,
            metrics: metrics,
            in: context
        )
        NSGraphicsContext.restoreGraphicsState()

        return context.makeImage()
    }

    /// `dpi` を渡すと PNG に解像度を書き込む。Retina の撮影画像は 144 にして、エディタが文字サイズを合わせられるようにする
    static func pngData(from image: CGImage, dpi: CGFloat? = nil) -> Data? {
        imageData(from: image, format: .png, dpi: dpi)
    }

    /// 指定した形式で書き出す。JPEG は画質 0.9。`dpi` は形式にかかわらず書き込む
    static func imageData(from image: CGImage, format: ScreenshotFileFormat, dpi: CGFloat? = nil) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            format.utType.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        var properties: [CFString: Any] = [:]
        if let dpi, dpi.isFinite, dpi > 0 {
            properties[kCGImagePropertyDPIWidth] = dpi
            properties[kCGImagePropertyDPIHeight] = dpi
        }
        if let quality = format.compressionQuality {
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(destination, image, properties.isEmpty ? nil : properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }

    /// Slack やブラウザへ貼り付けられるよう、PNG と TIFF の両方を置く
    @discardableResult
    static func copyToPasteboard(_ image: CGImage, pasteboard: NSPasteboard = .general) -> Bool {
        guard let pngData = pngData(from: image) else {
            return false
        }

        let bitmap = NSBitmapImageRep(cgImage: image)
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        if let tiffData = bitmap.tiffRepresentation {
            item.setData(tiffData, forType: .tiff)
        }

        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    /// 元ファイルと同じフォルダに「元名-edited.png」を作る。既にあれば連番を付ける
    static func outputURL(
        for sourceURL: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let folderURL = sourceURL.deletingLastPathComponent()
        let baseName = sourceURL.deletingPathExtension().lastPathComponent + editedSuffix

        var candidate = folderURL.appendingPathComponent("\(baseName).png", isDirectory: false)
        var number = 2
        while fileExists(candidate) {
            candidate = folderURL.appendingPathComponent("\(baseName)-\(number).png", isDirectory: false)
            number += 1
        }
        return candidate
    }

    /// 元ファイルの隣に保存する。`replacing` に同じ編集中に作ったファイルを渡すと、それを上書きする
    static func save(
        _ image: CGImage,
        nextTo sourceURL: URL,
        replacing previousURL: URL? = nil,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) throws -> URL {
        guard let data = pngData(from: image) else {
            throw AnnotatedImageExportError.encodeFailed
        }

        // 前回の保存先が消されていたり、別のフォルダに移っていたりしたら新しい名前で作る
        if let previousURL,
           previousURL.deletingLastPathComponent().standardizedFileURL
            == sourceURL.deletingLastPathComponent().standardizedFileURL,
           fileExists(previousURL) {
            try data.write(to: previousURL, options: [.atomic])
            return previousURL
        }

        let destinationURL = outputURL(for: sourceURL, fileExists: fileExists)
        // ほかのファイルを上書きしないよう、新規作成のみ許可する
        try data.write(to: destinationURL, options: [.withoutOverwriting])
        return destinationURL
    }

    /// スクリーンショットをフォルダへ新規保存する。既存のファイルは上書きしない
    static func saveScreenshot(
        _ image: CGImage,
        in folderURL: URL,
        date: Date,
        dpi: CGFloat?,
        format: ScreenshotFileFormat = .png,
        template: String = ScreenshotGeometry.defaultFileNameTemplate,
        timeZone: TimeZone = .current,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) throws -> URL {
        guard let data = imageData(from: image, format: format, dpi: dpi) else {
            throw AnnotatedImageExportError.encodeFailed
        }

        let destinationURL = ScreenshotGeometry.outputURL(
            in: folderURL,
            template: template,
            format: format,
            date: date,
            timeZone: timeZone,
            fileExists: fileExists
        )
        try data.write(to: destinationURL, options: [.withoutOverwriting])
        return destinationURL
    }
}
