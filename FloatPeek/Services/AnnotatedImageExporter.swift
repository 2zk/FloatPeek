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
        guard let context = makeContext(width: width, height: height, matching: image) else {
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

    /// `image` と同じ色空間（RGB のとき。Display P3 など）と階調（16bit 以上なら 16bit）で描く CGContext。
    /// sRGB・8bit に丸めて、広い色域の色や 16bit の階調を失わないようにする。作れない組み合わせなら sRGB・8bit にする
    nonisolated static func makeContext(
        width: Int,
        height: Int,
        matching image: CGImage,
        isOpaque: Bool = false
    ) -> CGContext? {
        let sourceColorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)
        var candidates: [(CGColorSpace?, Int)] = []
        if image.bitsPerComponent > 8 {
            candidates.append((sourceColorSpace, 16))
        }
        candidates += [(sourceColorSpace, 8), (sRGB, 8)]

        let alphaInfo: CGImageAlphaInfo = isOpaque ? .noneSkipLast : .premultipliedLast
        for (colorSpace, bitsPerComponent) in candidates {
            guard let colorSpace,
                  let context = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: bitsPerComponent,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: alphaInfo.rawValue
                  ) else {
                continue
            }
            return context
        }
        return nil
    }

    /// `dpi` を渡すと PNG に解像度を書き込む。Retina の撮影画像は 144 にして、エディタが文字サイズを合わせられるようにする
    static func pngData(from image: CGImage, dpi: CGFloat? = nil) -> Data? {
        imageData(from: image, format: .png, dpi: dpi)
    }

    /// 指定した形式で書き出す。JPEG は画質 0.9。`dpi` は形式にかかわらず書き込む。
    /// JPEG は透明を持てないため、透明な部分を白で塗ってから書き出す（そのままだと黒くなる）
    static func imageData(from image: CGImage, format: ScreenshotFileFormat, dpi: CGFloat? = nil) -> Data? {
        let image = format == .jpeg ? (flattenedOnWhite(image) ?? image) : image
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

    /// 透明を含む画像を白の背景に重ねる。透明を持たない画像はそのまま返す
    static func flattenedOnWhite(_ image: CGImage) -> CGImage? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return image
        default:
            break
        }

        guard let context = makeContext(width: image.width, height: image.height, matching: image, isOpaque: true) else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// Slack やブラウザへ貼り付けられるよう、PNG と TIFF の両方を置く。
    /// `dpi` を渡すと両方に解像度を書き込み、Retina の画像が貼り付け先で 2 倍の大きさにならないようにする
    @discardableResult
    static func copyToPasteboard(
        _ image: CGImage,
        dpi: CGFloat? = nil,
        pasteboard: NSPasteboard = .general
    ) -> Bool {
        guard let pngData = pngData(from: image, dpi: dpi) else {
            return false
        }

        let bitmap = NSBitmapImageRep(cgImage: image)
        if let dpi, dpi.isFinite, dpi > 0 {
            // TIFF の解像度はポイント単位の大きさから決まる
            bitmap.size = NSSize(
                width: CGFloat(bitmap.pixelsWide) * 72 / dpi,
                height: CGFloat(bitmap.pixelsHigh) * 72 / dpi
            )
        }
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        if let tiffData = bitmap.tiffRepresentation {
            item.setData(tiffData, forType: .tiff)
        }

        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    /// 元ファイルと同じフォルダに「元名-edited.png」（JPEG は .jpg）を作る。既にあれば連番を付ける。
    /// 編集済みの画像をもう一度編集したときは「-edited-edited」にせず、連番を進める
    static func outputURL(
        for sourceURL: URL,
        format: ScreenshotFileFormat = .png,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let folderURL = sourceURL.deletingLastPathComponent()
        let baseName = baseNameRemovingEditedSuffix(sourceURL.deletingPathExtension().lastPathComponent)
            + editedSuffix
        let fileExtension = format.fileExtension

        var candidate = folderURL.appendingPathComponent("\(baseName).\(fileExtension)", isDirectory: false)
        var number = 2
        while fileExists(candidate) {
            candidate = folderURL.appendingPathComponent(
                "\(baseName)-\(number).\(fileExtension)",
                isDirectory: false
            )
            number += 1
        }
        return candidate
    }

    /// 末尾の「-edited」または「-edited-数字」を取り除く。取り除くと空になる場合は元の名前のまま
    static func baseNameRemovingEditedSuffix(_ name: String) -> String {
        guard let range = name.range(of: #"-edited(-\d+)?$"#, options: .regularExpression) else {
            return name
        }
        let stripped = String(name[..<range.lowerBound])
        return stripped.isEmpty ? name : stripped
    }

    /// 元ファイルの隣に保存する。`replacing` に同じ編集中に作ったファイルを渡すと、それを上書きする
    static func save(
        _ image: CGImage,
        nextTo sourceURL: URL,
        replacing previousURL: URL? = nil,
        format: ScreenshotFileFormat = .png,
        dpi: CGFloat? = nil,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) throws -> URL {
        guard let data = imageData(from: image, format: format, dpi: dpi) else {
            throw AnnotatedImageExportError.encodeFailed
        }

        // 前回の保存先が消されていたり、別のフォルダに移っていたりしたら新しい名前で作る。
        // 形式を変えたときも、拡張子と中身が食い違わないよう新しい名前で作る
        if let previousURL,
           previousURL.deletingLastPathComponent().standardizedFileURL
            == sourceURL.deletingLastPathComponent().standardizedFileURL,
           fileFormat(forExtension: previousURL.pathExtension) == format,
           fileExists(previousURL) {
            try data.write(to: previousURL, options: [.atomic])
            return previousURL
        }

        let destinationURL = outputURL(for: sourceURL, format: format, fileExists: fileExists)
        // ほかのファイルを上書きしないよう、新規作成のみ許可する
        try data.write(to: destinationURL, options: [.withoutOverwriting])
        return destinationURL
    }

    /// 拡張子から上書き保存できる形式を決める。PNG と JPEG 以外は nil
    static func fileFormat(forExtension fileExtension: String) -> ScreenshotFileFormat? {
        switch fileExtension.lowercased() {
        case "png":
            return .png
        case "jpg", "jpeg":
            return .jpeg
        default:
            return nil
        }
    }

    /// 撮影した直後の画像など、元ファイルを同じ形式のまま上書きする
    static func overwrite(_ image: CGImage, at url: URL, dpi: CGFloat?) throws {
        guard let format = fileFormat(forExtension: url.pathExtension),
              let data = imageData(from: image, format: format, dpi: dpi) else {
            throw AnnotatedImageExportError.encodeFailed
        }
        try data.write(to: url, options: [.atomic])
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
