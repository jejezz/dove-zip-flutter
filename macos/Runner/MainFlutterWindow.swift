import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  private var titleBarStyle: TitleBarStyle?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    titleBarStyle = TitleBarStyle(window: self, controller: flutterViewController)
    ServicesBridge.shared.attach(to: flutterViewController)
    DefaultAppBridge.attach(to: flutterViewController)

    super.awakeFromNib()
  }
}

/// 설정의 "기본 앱으로 설정" — Dart의 `MacDefaultAppRegistrar`가 확장자 목록을
/// 넘기면, 확장자마다 이 앱을 Finder 기본 앱으로 정하고 실패한 확장자 목록을
/// 돌려준다(전부 됐으면 빈 목록). 이 앱이 열 수 있다는 선언은 Info.plist의
/// `CFBundleDocumentTypes`에 이미 있다.
enum DefaultAppBridge {
  static func attach(to controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "dove_zip/default_app",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "setAsDefault", let extensions = call.arguments as? [String] else {
        result(FlutterMethodNotImplemented)
        return
      }
      Task { @MainActor in
        result(await setAsDefault(extensions, app: Bundle.main.bundleURL))
      }
    }
  }

  /// 하나씩 차례로 바꾼다 — 동시에 부르면 macOS가 확인 창을 여러 개 띄울 수 있다.
  /// 이 SDK의 Swift 이름은 `async throws`인 `setDefaultApplication(at:toOpen:)`
  /// 하나뿐이다(완료 블록 형태는 Swift에 들어오지 않는다).
  @MainActor
  private static func setAsDefault(_ extensions: [String], app: URL) async -> [String] {
    var failed: [String] = []
    for ext in extensions {
      guard let type = UTType(filenameExtension: ext) else {
        failed.append(ext)
        continue
      }
      do {
        try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
      } catch {
        failed.append(ext)
      }
    }
    return failed
  }
}

// From jejezz/application-release-templates common/ (conventions/title-bar.md)

/// 제목 표시줄을 바로 아래 앱 바와 같은 색으로 잇는다. 투명하게 하면 그 자리에 창 배경색이 보인다.
/// 내용 영역은 Flutter가 덮으므로 배경색은 제목 표시줄에만 보인다. 글자·신호등 단추는 OS가
/// 창의 밝기(`windowManager.setBrightness`)에 맞춰 그리고 창 테두리도 OS가 그린다. 색은 lib/window/title_bar_style.dart가 보낸다.
final class TitleBarStyle {
  private weak var window: NSWindow?
  private var background: NSColor?
  private var hideTitle = false
  private var observers: [NSObjectProtocol] = []

  init(window: NSWindow, controller: FlutterViewController) {
    self.window = window
    let channel = FlutterMethodChannel(
      name: "app/title_bar", binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setStyle" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [Any], args.count == 5,
        let argb = (args[0] as? NSNumber)?.int64Value, let hide = args[4] as? Bool
      else {
        result(FlutterError(
          code: "bad-args",
          message: "setStyle expects [caption, activeText, inactiveText, border, hideTitle]",
          details: nil))
        return
      }
      self?.background = NSColor(
        srgbRed: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
        blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
      self?.hideTitle = hide
      self?.apply(fullScreen: self?.window?.styleMask.contains(.fullScreen) ?? false)
      result(nil)
    }
    // 전체 화면에서는 메뉴 막대와 함께 내려오는 제목 표시줄이 내용 위에 겹치므로 투명을 끈다.
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main
      ) { [weak self] _ in self?.apply(fullScreen: true) },
      center.addObserver(
        forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main
      ) { [weak self] _ in self?.apply(fullScreen: false) },
    ]
  }

  deinit { observers.forEach(NotificationCenter.default.removeObserver) }

  private func apply(fullScreen: Bool) {
    guard let window, let background else { return }
    window.backgroundColor = background
    window.titlebarAppearsTransparent = !fullScreen
    window.titleVisibility = hideTitle && !fullScreen ? .hidden : .visible
  }
}
