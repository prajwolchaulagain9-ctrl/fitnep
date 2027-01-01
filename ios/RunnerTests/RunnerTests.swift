import Flutter
import UIKit
import XCTest

class RunnerTests: XCTestCase {

  func testGivenRunnerBundle_whenReadingDisplayName_thenItIsFitNep() {
    let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    XCTAssertEqual(displayName, "FitNep")
  }

}
