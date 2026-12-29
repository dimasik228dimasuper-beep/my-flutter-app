import Flutter
import UIKit

import FirebaseCore
import FirebaseMessaging
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var deepLinkChannel: FlutterMethodChannel?
  private var pendingLink: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let url = launchOptions?[UIApplication.LaunchOptionsKey.url] as? URL {
      pendingLink = url.absoluteString
    }
    // APNs: делегируем системные уведомления FlutterAppDelegate и сразу
    // регистрируем устройство для удалённых пушей (OneSignal + FCM).
    UNUserNotificationCenter.current().delegate = self
    application.registerForRemoteNotifications()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "sline/deeplink",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "getInitialLink" {
        let link = self?.pendingLink
        self?.pendingLink = nil
        result(link)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    deepLinkChannel = channel
  }

  /// Обрабатывает sline://open?u=username и https://sline-chat.web.app/@username.
  /// Возвращает true, если ссылка относится к SLine.
  @discardableResult
  func handleDeepLink(_ url: URL) -> Bool {
    let scheme = url.scheme?.lowercased() ?? ""
    let host = url.host?.lowercased() ?? ""
    let isSLineLink =
      scheme == "sline" ||
      (scheme == "https" && host == "sline-chat.web.app" && url.path.hasPrefix("/@"))
    guard isSLineLink else { return false }

    let raw = url.absoluteString
    pendingLink = raw
    deepLinkChannel?.invokeMethod("onLink", arguments: raw)
    return true
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if handleDeepLink(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }
}
