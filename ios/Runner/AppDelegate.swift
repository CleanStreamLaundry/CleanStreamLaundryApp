import UIKit
import CoreBluetooth
import SecureAccess
import Flutter
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let door = DoorReader()
  private var themeObserver: NSObjectProtocol?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
    }

    let launched = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    if let controller = window?.rootViewController as? FlutterViewController {
      FlutterMethodChannel(name: "cleanstream/door", binaryMessenger: controller.binaryMessenger)
        .setMethodCallHandler { [weak self] call, result in
          self?.door.handle(call, result: result)
        }
    }
    applySavedTheme()
    // SharedPreferences is the existing theme source for Flutter and native views.
    themeObserver = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.applySavedTheme()
    }
    return launched
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    door.stop()
    super.applicationWillResignActive(application)
  }

  private func applySavedTheme() {
    let style: UIUserInterfaceStyle =
      UserDefaults.standard.string(forKey: "flutter.themeData") == "darkMode" ? .dark : .light
    if window?.overrideUserInterfaceStyle != style {
      window?.overrideUserInterfaceStyle = style
    }
  }

  deinit {
    if let themeObserver {
      NotificationCenter.default.removeObserver(themeObserver)
    }
  }
}

// All mutable reader state lives on the main queue. A fresh delegate scopes
// delayed SDK callbacks to the attempt that initiated the exchange.
private final class DoorReader {
  private var active: ReaderAttempt?
  private var bluetooth: CBCentralManager?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "stop" {
      if let id = call.arguments as? String, id == active?.id { stop() }
      return result(nil)
    }
    guard call.method == "check" || call.method == "present" else {
      return result(FlutterMethodNotImplemented)
    }
    guard UIApplication.shared.applicationState == .active, active == nil else {
      return result("canceled")
    }
    if CBManager.authorization == .notDetermined {
      // Ask before requesting a provider credential. The system prompt can
      // suspend the app. After approval the user initiates a fresh request.
      bluetooth = CBCentralManager(delegate: nil, queue: .main)
      return result("bluetooth")
    }
    guard CBManager.authorization == .allowedAlways else { return result("bluetooth") }
    if call.method == "check" { return result("ready") }
    guard let data = call.arguments as? [String: Any],
          let id = data["attempt"] as? String,
          let ttl = data["ttl"] as? Int, (1...30000).contains(ttl),
          let org = data["organization"] as? Int, org > 0,
          let credential = data["credential"] as? [String: Any],
          let loginID = credential["id"] as? Int,
          let token = credential["secret"] as? String,
          let key = credential["phone_key"] as? String,
          let certificate = credential["online_certificate"] as? String else {
      return result("failed")
    }
    let deadline = DispatchTime.now() + .milliseconds(ttl)
    let attempt = ReaderAttempt(id: id, organization: org, deadline: deadline,
      login: Login(id: loginID, token: token, key: key, certificate: certificate),
      result: result) { [weak self] outcome in
        if self?.active?.id == id { self?.stop(outcome) }
      }
    active = attempt
    TapToAccessManager.shared.delegate = attempt
    TapToAccessManager.shared.start()
    DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self] in
      if self?.active?.id == id { self?.stop("expired") }
    }
  }

  func stop(_ outcome: String = "canceled") {
    guard let current = active else { return }
    active = nil
    current.login = nil
    TapToAccessManager.shared.delegate = nil
    TapToAccessManager.shared.stop()
    current.result(outcome)
  }
}

private final class ReaderAttempt: TapToAccessDelegate, @unchecked Sendable {
  let id: String
  let organization: Int
  let deadline: DispatchTime
  var login: Login?
  let result: FlutterResult
  let finish: (String) -> Void

  init(id: String, organization: Int, deadline: DispatchTime, login: Login,
       result: @escaping FlutterResult, finish: @escaping (String) -> Void) {
    self.id = id
    self.organization = organization
    self.deadline = deadline
    self.login = login
    self.result = result
    self.finish = finish
  }

  func tapToAccessClientID() async -> Int { 1065 }

  func tapToAccessLoginForOrganization(_ organization: Int?) async -> Login? {
    await MainActor.run {
      guard organization == self.organization, .now() < deadline,
            UIApplication.shared.applicationState == .active else { return nil }
      defer { login = nil }
      return login
    }
  }

  func tapToAccessSuccess(online: Bool, duration: TimeInterval) {
    DispatchQueue.main.async { self.finish(online ? "presented" : "failed") }
  }

  func tapToAccessFailure(error: TapToAccessError, duration: TimeInterval) {
    DispatchQueue.main.async { self.finish("failed") }
  }
}
