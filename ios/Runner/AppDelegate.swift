#if canImport(AlarmKit)
import AlarmKit
import AppIntents
import SwiftUI
#endif
import AVFoundation
import AudioToolbox
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let snooze = SnoozeReminder()
  private let alarmPlayer = IOSAlarmPlayer()
  private let vibrationPlayer = IOSVibrationPlayer()
  private var alarmChannel: FlutterMethodChannel?
  private let garminBridge = IOSGarminBridge()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "argus/alarm",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleAlarmMethodCall(call, result: result)
    }
    alarmChannel = channel

    garminBridge.attach(messenger: engineBridge.applicationRegistrar.messenger())
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if handleGarminCallback(url) { return true }
    return super.application(app, open: url, options: options)
  }

  func handleGarminCallback(_ url: URL) -> Bool {
    garminBridge.handleDeviceSelection(url)
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    snooze.cancel()
    alarmPlayer.stop()
    vibrationPlayer.stop()
    super.applicationWillTerminate(application)
  }

  private func handleAlarmMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "supportsAlarmKit":
      #if canImport(AlarmKit)
      if #available(iOS 26, *) { result(true) } else { result(false) }
      #else
      result(false)
      #endif
    case "prepareSnooze":
      Task { @MainActor in
        #if canImport(AlarmKit)
        if #available(iOS 26, *) {
          let manager = AlarmManager.shared
          if manager.authorizationState == .notDetermined {
            _ = try? await manager.requestAuthorization()
          }
          result(manager.authorizationState == .authorized)
          return
        }
        #endif
        result(false)
      }
    case "scheduleSnooze":
      let arguments = call.arguments as? [String: Any]
      let durationSeconds = max(
        10,
        min(60, (arguments?["durationSeconds"] as? NSNumber)?.intValue ?? 60)
      )
      let id = snooze.begin()
      Task { @MainActor in
        do {
          result(try await snooze.schedule(id, durationSeconds: durationSeconds))
        } catch {
          result(FlutterError(code: "snooze_failed", message: error.localizedDescription, details: nil))
        }
      }
    case "cancelSnooze":
      snooze.cancel()
      result(nil)
    case "play":
      let arguments = call.arguments as? [String: Any]
      let volume = (arguments?["volume"] as? NSNumber)?.doubleValue ?? 1.0
      do {
        try alarmPlayer.play(volume: volume)
        result(nil)
      } catch {
        result(
          FlutterError(
            code: "alarm_play_failed",
            message: error.localizedDescription,
            details: nil
          )
        )
      }
    case "stop":
      alarmPlayer.stop()
      vibrationPlayer.stop()
      result(nil)
    case "getAlarmVolumeState":
      let volume = alarmPlayer.currentOutputVolume()
      result(["current": Int((volume * 100).rounded()), "max": 100, "percent": volume])
    case "openSoundSettings":
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(
          FlutterError(
            code: "settings_unavailable",
            message: "設定画面を開けませんでした",
            details: nil
          )
        )
        return
      }
      UIApplication.shared.open(url) { opened in
        result(opened)
      }
    case "startVibration":
      vibrationPlayer.start()
      result(nil)
    case "stopVibration":
      vibrationPlayer.stop()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

class GarminSceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    for context in connectionOptions.urlContexts {
      if (UIApplication.shared.delegate as? AppDelegate)?.handleGarminCallback(context.url) == true {
        break
      }
    }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    for context in URLContexts {
      if (UIApplication.shared.delegate as? AppDelegate)?.handleGarminCallback(context.url) == true {
        return
      }
    }
    super.scene(scene, openURLContexts: URLContexts)
  }
}

private final class IOSAlarmPlayer: NSObject {
  private var player: AVAudioPlayer?
  private var isAlarming = false
  private var lastVolume = 1.0

  override init() {
    super.init()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleAudioSessionInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: AVAudioSession.sharedInstance()
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  func play(volume: Double) throws {
    lastVolume = min(max(volume, 0), 1)
    // Lifecycle callbacks can race with screen lock. Keep a playing session
    // alive because iOS may reject a new activation in the background.
    if let player, player.isPlaying {
      player.volume = Float(lastVolume)
      return
    }
    isAlarming = true

    do {
      try startPlayback(volume: lastVolume)
    } catch {
      isAlarming = false
      try? AVAudioSession.sharedInstance().setActive(
        false,
        options: .notifyOthersOnDeactivation
      )
      throw error
    }
  }

  func currentOutputVolume() -> Double {
    let session = AVAudioSession.sharedInstance()
    if isAlarming || (player?.isPlaying ?? false) {
      return Double(AVAudioSession.sharedInstance().outputVolume)
    }
    // AVAudioSession.outputVolume can return a stale cached value while the
    // session is inactive. Activate briefly with .ambient + .mixWithOthers so
    // other audio is not interrupted.
    try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
    let activated = (try? session.setActive(true)) != nil
    let volume = Double(AVAudioSession.sharedInstance().outputVolume)
    if activated {
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
    return volume
  }

  func stop() {
    isAlarming = false
    player?.stop()
    player = nil
    try? AVAudioSession.sharedInstance().setActive(
      false,
      options: .notifyOthersOnDeactivation
    )
  }

  private func startPlayback(volume: Double) throws {
    player?.stop()
    player = nil

    guard let soundURL = Bundle.main.url(forResource: "alarm", withExtension: "caf") else {
      throw IOSAlarmError.missingSoundResource
    }

    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(.playback, mode: .default)
      try session.setActive(true)
    } catch {
      // A background app may not interrupt another active audio session.
      NSLog("ARGUS audio activation failed, retrying mixed: %@", error.localizedDescription)
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
    }

    let player = try AVAudioPlayer(contentsOf: soundURL)
    player.numberOfLoops = -1
    player.volume = Float(min(max(volume, 0), 1))
    player.prepareToPlay()
    guard player.play() else {
      throw IOSAlarmError.playbackFailed
    }
    self.player = player
  }

  @objc private func handleAudioSessionInterruption(_ notification: Notification) {
    guard
      let userInfo = notification.userInfo,
      let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: rawType)
    else {
      return
    }

    switch type {
    case .began:
      player?.pause()
    case .ended:
      guard isAlarming else {
        return
      }
      do {
        try startPlayback(volume: lastVolume)
      } catch {
        isAlarming = false
        player = nil
        try? AVAudioSession.sharedInstance().setActive(
          false,
          options: .notifyOthersOnDeactivation
        )
      }
    @unknown default:
      return
    }
  }
}

private final class IOSVibrationPlayer {
  private var timer: Timer?

  func start() {
    if timer != nil {
      return
    }

    vibrate()
    let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
      self?.vibrate()
    }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  func stop() {
    timer?.invalidate()
    timer = nil
  }

  private func vibrate() {
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
  }
}

private enum IOSAlarmError: LocalizedError {
  case missingSoundResource
  case playbackFailed

  var errorDescription: String? {
    switch self {
    case .missingSoundResource:
      return "alarm.caf is missing from the iOS app bundle."
    case .playbackFailed:
      return "iOS could not start alarm playback."
    }
  }
}

#if canImport(AlarmKit)
@available(iOS 26, *)
private struct SnoozeMetadata: AlarmMetadata {}

@available(iOS 26, *)
struct OpenArgusFromAlarmIntent: LiveActivityIntent {
  static var title: LocalizedStringResource { "ARGUSを開く" }
  static var isDiscoverable: Bool { false }
  static var supportedModes: IntentModes { .foreground(.immediate) }

  init() {}

  func perform() async throws -> some IntentResult {
    .result()
  }
}
#endif

@MainActor
private final class SnoozeReminder {
  private let key = "argus.pendingSnoozeID"
  private var pendingID: UUID? {
    get { UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:)) }
    set { UserDefaults.standard.set(newValue?.uuidString, forKey: key) }
  }

  func begin() -> UUID {
    cancel()
    let id = UUID()
    pendingID = id
    return id
  }

  func schedule(_ id: UUID, durationSeconds: Int) async throws -> String {
    guard pendingID == id else { throw CancellationError() }
    let clampedSeconds = max(10, min(60, durationSeconds))
    let deadline = Date().addingTimeInterval(TimeInterval(clampedSeconds))
    #if canImport(AlarmKit)
    if #available(iOS 26, *), AlarmManager.shared.authorizationState == .authorized {
      do {
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
          alert = AlarmPresentation.Alert(title: "ARGUS：競技エリアを確認してください")
        } else {
          alert = AlarmPresentation.Alert(
            title: "ARGUS：競技エリアを確認してください",
            stopButton: AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.fill")
          )
        }
        let attributes = AlarmAttributes(
          presentation: AlarmPresentation(alert: alert), metadata: SnoozeMetadata(), tintColor: .red
        )
        _ = try await AlarmManager.shared.schedule(
          id: id,
          configuration: .alarm(
            schedule: .fixed(deadline),
            attributes: attributes,
            stopIntent: OpenArgusFromAlarmIntent(),
            sound: .named("alarm.caf")
          )
        )
        // Recovery or race termination can occur while the system schedules the alarm.
        if pendingID != id { remove(id) }
        return "AlarmKit"
      } catch {
        NSLog("ARGUS AlarmKit scheduling failed: %@", error.localizedDescription)
      }
    }
    #endif
    guard pendingID == id else { throw CancellationError() }
    let content = UNMutableNotificationContent()
    let durationLabel = clampedSeconds == 60 ? "1分間" : "\(clampedSeconds)秒間"
    content.title = "ARGUS警告"
    content.body = "\(durationLabel)の停止が終了しました。競技エリアを確認してください。"
    content.sound = UNNotificationSound(named: UNNotificationSoundName("alarm.caf"))
    content.interruptionLevel = .timeSensitive
    let trigger = UNTimeIntervalNotificationTrigger(
      timeInterval: max(1, deadline.timeIntervalSinceNow), repeats: false
    )
    try await UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: id.uuidString, content: content, trigger: trigger)
    )
    if pendingID != id { remove(id) }
    return "notification"
  }

  func cancel() {
    guard let id = pendingID else { return }
    pendingID = nil
    remove(id)
  }

  private func remove(_ id: UUID) {
    #if canImport(AlarmKit)
    if #available(iOS 26, *) {
      let manager = AlarmManager.shared
      if manager.authorizationState == .authorized {
        do {
          try manager.cancel(id: id)
        } catch {
          NSLog("ARGUS alarm cancellation: %@", error.localizedDescription)
        }
      }
    }
    #endif
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
  }
}
