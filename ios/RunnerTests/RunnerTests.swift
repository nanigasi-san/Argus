import Flutter
import UIKit
import XCTest

class RunnerTests: XCTestCase {

  func testAlarmSoundIsBundled() {
    XCTAssertNotNil(Bundle.main.url(forResource: "alarm", withExtension: "caf"))
  }

  func testRequiredBackgroundModesAreEnabled() {
    let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
    XCTAssertEqual(Set(modes ?? []), Set(["audio", "location"]))
  }

  func testLocationPurposeStringsExplainBackgroundMonitoring() {
    let whenInUse = Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") as? String
    let always = Bundle.main.object(forInfoDictionaryKey: "NSLocationAlwaysAndWhenInUseUsageDescription") as? String
    let alarmKit = Bundle.main.object(forInfoDictionaryKey: "NSAlarmKitUsageDescription") as? String

    XCTAssertTrue(whenInUse?.contains("競技エリア") == true)
    XCTAssertTrue(always?.contains("画面ロック中") == true)
    XCTAssertTrue(always?.contains("離脱を検知") == true)
    XCTAssertTrue(alarmKit?.contains("アラーム") == true)
  }

  func testSceneLifecycleIsConfigured() {
    let manifest = Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any]
    XCTAssertEqual(manifest?["UIApplicationSupportsMultipleScenes"] as? Bool, false)

    let configurations = manifest?["UISceneConfigurations"] as? [String: Any]
    let appScenes = configurations?["UIWindowSceneSessionRoleApplication"] as? [[String: Any]]
    let scene = appScenes?.first

    XCTAssertEqual(scene?["UISceneClassName"] as? String, "UIWindowScene")
    let delegateName = scene?["UISceneDelegateClassName"] as? String
    XCTAssertTrue(delegateName?.hasSuffix(".GarminSceneDelegate") == true)
    XCTAssertNotNil(delegateName.flatMap(NSClassFromString))
    XCTAssertEqual(scene?["UISceneStoryboardFile"] as? String, "Main")
  }

}

final class FlutterIntegrationTests: XCTestCase {

  func testAllFlutterE2ESuites() {
    guard let pluginClass = NSClassFromString("IntegrationTestPlugin") as? NSObject.Type else {
      XCTFail("IntegrationTestPlugin is not linked into Runner.app")
      return
    }
    guard let plugin = pluginClass.perform(NSSelectorFromString("instance"))?.takeUnretainedValue() as? NSObject else {
      XCTFail("Failed to obtain IntegrationTestPlugin.instance")
      return
    }

    let deadline = Date().addingTimeInterval(600)
    while plugin.value(forKey: "testResults") == nil {
      if Date() >= deadline {
        XCTFail("Timed out waiting for Flutter integration_test results")
        return
      }
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
    }

    guard let results = plugin.value(forKey: "testResults") as? [String: String], !results.isEmpty else {
      XCTFail("Flutter integration_test returned no test results")
      return
    }

    var failures: [String] = []
    for (name, status) in results.sorted(by: { $0.key < $1.key }) {
      NSLog("ARGUS_E2E_RESULT %@ => %@", status, name)
      if status != "success" {
        failures.append("\(name): \(status)")
      }
    }

    if let jsonData = try? JSONSerialization.data(withJSONObject: results, options: [.sortedKeys]) {
      let reportAttachment = XCTAttachment(data: jsonData, uniformTypeIdentifier: "public.json")
      reportAttachment.name = "flutter-e2e-results.json"
      reportAttachment.lifetime = .keepAlways
      add(reportAttachment)
      if let jsonText = String(data: jsonData, encoding: .utf8) {
        NSLog("ARGUS_E2E_SUMMARY_JSON %@", jsonText)
      }
    }

    if let screenshots = plugin.value(forKey: "capturedScreenshotsByName") as? [String: UIImage] {
      for (name, image) in screenshots.sorted(by: { $0.key < $1.key }) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
      }
    }

    XCTAssertTrue(
      failures.isEmpty,
      "Flutter E2E failures (\(failures.count)/\(results.count)):\n" + failures.joined(separator: "\n")
    )
  }

}
