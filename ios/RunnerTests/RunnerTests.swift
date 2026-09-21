import Flutter
import UIKit
import XCTest

class RunnerTests: XCTestCase {

  func testApplicationIdentifier() {
    XCTAssertEqual(Bundle.main.bundleIdentifier, "ai.usefulapps.smartvoicechat")
  }

  func testBackgroundAudioAndMicrophoneDisclosureAreConfigured() {
    let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
    XCTAssertTrue(modes?.contains("audio") == true)
    XCTAssertFalse(modes?.contains("voip") == true)
    let disclosure = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
    XCTAssertFalse(disclosure?.isEmpty ?? true)
  }

  func testASecondStoryboardEngineIsNotCreated() {
    XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "UIMainStoryboardFile"))
    let manifest = Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any]
    let configurations = manifest?["UISceneConfigurations"] as? [String: Any]
    let applicationScenes = configurations?["UIWindowSceneSessionRoleApplication"] as? [[String: Any]]
    XCTAssertEqual(applicationScenes?.count, 1)
    XCTAssertNil(applicationScenes?.first?["UISceneStoryboardFile"])
  }

}
