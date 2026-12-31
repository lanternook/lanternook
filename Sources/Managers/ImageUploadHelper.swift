import UIKit

/// 上传前图片预处理（对照 NG ImageCompressor）：限制最长边、逐步降质量/尺寸，控制在站点约 2MB 上限内。
enum ImageUploadHelper {
    static let defaultMaxBytes = 2 * 1024 * 1024
    private static let maxDimension: CGFloat = 2560

    static func prepareJPEG(from image: UIImage, maxBytes: Int = defaultMaxBytes) -> Data? {
        let pixelW = max(1, image.size.width * image.scale)
        let pixelH = max(1, image.size.height * image.scale)
        let longest = max(pixelW, pixelH)
        var targetSize = image.size
        if longest > maxDimension {
            let ratio = maxDimension / longest
            targetSize = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        }
        let base = resized(image, to: targetSize)
        let scaleSteps: [CGFloat] = [1.0, 0.85, 0.7, 0.55, 0.4, 0.28, 0.18, 0.12]
        let qualities: [CGFloat] = [0.8, 0.7, 0.6, 0.5, 0.4]
        var smallest: Data?
        for (index, scale) in scaleSteps.enumerated() {
            let size = CGSize(width: max(64, targetSize.width * scale), height: max(64, targetSize.height * scale))
            let img = index == 0 ? base : resized(image, to: size)
            for q in qualities {
                guard let data = img.jpegData(compressionQuality: q) else { continue }
                if smallest == nil || data.count < smallest!.count { smallest = data }
                if data.count <= maxBytes { return data }
            }
        }
        return smallest
    }

    private static func resized(_ image: UIImage, to size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
