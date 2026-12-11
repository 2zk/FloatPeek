import AppKit
@preconcurrency import ScreenCaptureKit

/// 撮影時点の1画面ぶんの静止画
struct CapturedScreen {
    /// 画面の位置と大きさ（AppKit のグローバル座標、ポイント）
    let screenFrame: CGRect
    /// 画面全体の画像（画素）。Retina なら screenFrame の 2 倍の大きさ
    let image: CGImage

    var scale: CGFloat {
        ScreenshotGeometry.scale(
            screenSize: screenFrame.size,
            imageSize: CGSize(width: image.width, height: image.height)
        )
    }
}

enum ScreenCaptureError: Error {
    case noDisplays
}

@MainActor
protocol ScreenCapturing {
    /// 画面収録が許可されているか
    func hasPermission() -> Bool
    /// 未許可なら、システムの許可ダイアログを出す。システムが表示するのは初回だけなので、表示したら true を返す
    func requestPermission() -> Bool
    /// すべての画面を撮る
    func captureScreens() async throws -> [CapturedScreen]
}

/// ScreenCaptureKit で各画面を撮る
struct ScreenCapturer: ScreenCapturing {
    func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    func requestPermission() -> Bool {
        let preferences = AppEnvironment.preferences
        let isFirstRequest = preferences.object(forKey: AppSettings.screenCapturePermissionRequestedKey) == nil
        preferences.set(true, forKey: AppSettings.screenCapturePermissionRequestedKey)
        _ = CGRequestScreenCaptureAccess()
        return isFirstRequest
    }

    func captureScreens() async throws -> [CapturedScreen] {
        let screens: [(displayID: CGDirectDisplayID, frame: CGRect)] = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return (CGDirectDisplayID(number.uint32Value), screen.frame)
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var capturedScreens: [CapturedScreen] = []
        for screen in screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
                continue
            }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let configuration = SCStreamConfiguration()
            let pixelScale = CGFloat(filter.pointPixelScale)
            configuration.width = Int((filter.contentRect.width * pixelScale).rounded())
            configuration.height = Int((filter.contentRect.height * pixelScale).rounded())
            configuration.showsCursor = false
            configuration.captureResolution = .best

            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )
            capturedScreens.append(CapturedScreen(screenFrame: screen.frame, image: image))
        }

        guard !capturedScreens.isEmpty else {
            throw ScreenCaptureError.noDisplays
        }
        return capturedScreens
    }
}
