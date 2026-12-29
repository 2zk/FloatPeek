import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// 画像に写った QR コードを読み取る。読み取った文字列を自動でクリップボードへ入れることはしない
enum QRCodeReader {
    /// 拡大して読み直すのは、短い辺がこの画素数より小さい画像だけ
    nonisolated static let upscaleThreshold = 600

    /// 画像全体から QR コードの文字列を探す。上から下、同じ高さなら左から右の順に返す。見つからなければ空の配列
    nonisolated static func decode(_ image: CGImage) throws -> [String] {
        if let payloads = try detectWithInversion(in: image) {
            return payloads
        }

        // 画面上で小さく写った QR は、拡大すると読める。拡大した画像でも反転を試す
        if min(image.width, image.height) < upscaleThreshold,
           let upscaled = upscaledImage(image, scale: 2),
           let payloads = try detectWithInversion(in: upscaled) {
            return payloads
        }
        return []
    }

    /// 上から行ごとにまとめ、行の中は左から並べた順番（元の配列の添字）を返す。
    /// boxes は Vision と同じ左下原点。先頭の QR から高さの半分以内のずれは同じ行とみなす
    nonisolated static func readingOrder(of boxes: [CGRect]) -> [Int] {
        let byTop = boxes.indices.sorted { boxes[$0].maxY > boxes[$1].maxY }
        var rows: [[Int]] = []
        for index in byTop {
            let box = boxes[index]
            if let rowHead = rows.last?.first.map({ boxes[$0] }),
               rowHead.maxY - box.maxY <= min(rowHead.height, box.height) / 2 {
                rows[rows.count - 1].append(index)
            } else {
                rows.append([index])
            }
        }
        return rows.flatMap { row in
            row.sorted { boxes[$0].minX < boxes[$1].minX }
        }
    }

    /// 文字列をプレーンテキストでクリップボードへ入れる。ユーザーがコピーを選んだときだけ呼ぶ
    @MainActor
    @discardableResult
    static func copy(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        guard !text.isEmpty else {
            return false
        }

        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    // MARK: - 内部処理

    /// そのままの画像で見つからなければ、色を反転して読み直す（暗い背景に白で描かれた QR 向け）。
    /// どちらでも見つからなければ nil
    private nonisolated static func detectWithInversion(in image: CGImage) throws -> [String]? {
        let payloads = try detect(in: image)
        if !payloads.isEmpty {
            return payloads
        }
        if let inverted = invertedImage(image) {
            let invertedPayloads = try detect(in: inverted)
            if !invertedPayloads.isEmpty {
                return invertedPayloads
            }
        }
        return nil
    }

    private nonisolated static func detect(in image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        // boundingBox は左下原点で 0〜1 に正規化されている
        let results = request.results ?? []
        let observations = readingOrder(of: results.map(\.boundingBox)).map { results[$0] }

        // 文字列にできない（バイナリの）QR は除き、同じ文字列は1つにまとめる
        var seen = Set<String>()
        return observations
            .compactMap(\.payloadStringValue)
            .filter { seen.insert($0).inserted }
    }

    private nonisolated static func invertedImage(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filter = CIFilter.colorInvert()
        filter.inputImage = input
        return render(filter.outputImage, extent: input.extent)
    }

    private nonisolated static func upscaledImage(_ image: CGImage, scale: Float) -> CGImage? {
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = CIImage(cgImage: image)
        filter.scale = scale
        filter.aspectRatio = 1
        guard let output = filter.outputImage else {
            return nil
        }
        return render(output, extent: output.extent.integral)
    }

    private nonisolated static func render(_ image: CIImage?, extent: CGRect) -> CGImage? {
        guard let image, !extent.isEmpty, !extent.isInfinite else {
            return nil
        }
        return CIContext().createCGImage(image, from: extent)
    }
}
