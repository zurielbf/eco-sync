import XCTest

final class PrimaryTabsTests: XCTestCase {
  @MainActor
  func testPrimaryTabsInLightAppearance() {
    capturePrimaryTabs(appearance: "Claro", name: "light")
  }

  @MainActor
  func testPrimaryTabsInDarkAppearance() {
    capturePrimaryTabs(appearance: "Oscuro", name: "dark")
  }

  @MainActor
  func testSettingsOpensPersistedDiagnostics() {
    let app = XCUIApplication()
    app.launch()
    app.tabBars.buttons["Ajustes"].tap()
    XCTAssertTrue(app.buttons["Compartir la última bitácora"].exists)
    app.buttons["Diagnóstico y bitácoras"].tap()
    let logs = app.buttons["Administrar bitácoras"]
    for _ in 0..<8 where !logs.isHittable { app.swipeUp() }
    XCTAssertTrue(logs.isHittable)
    logs.tap()
    XCTAssertTrue(app.navigationBars["Bitácoras"].waitForExistence(timeout: 5))
    let file = app.staticTexts.containing(NSPredicate(format: "label ENDSWITH %@", ".log")).firstMatch
    XCTAssertTrue(file.waitForExistence(timeout: 5))
    file.tap()
    XCTAssertTrue(app.navigationBars["Eventos de la sesión"].waitForExistence(timeout: 5))
  }

  @MainActor
  private func capturePrimaryTabs(appearance: String, name: String) {
    let app = XCUIApplication()
    app.launchArguments = ["-appearance", appearance]
    app.launch()
    XCTAssertTrue(app.staticTexts["Ford EcoSport"].waitForExistence(timeout: 10))
    let tabs = app.tabBars.firstMatch
    XCTAssertEqual(tabs.buttons.count, 4)

    let screens = [
      ("Inicio", "EcoSync", "01-inicio"),
      ("Navegar", "Navegar", "02-navegar"),
      ("Música", "Música", "03-musica"),
      ("Ajustes", "Ajustes", "04-ajustes")
    ]
    for (tab, title, filename) in screens {
      tabs.buttons[tab].tap()
      XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
      let attachment = XCTAttachment(screenshot: app.screenshot())
      attachment.name = "\(name)-\(filename)"
      attachment.lifetime = .keepAlways
      add(attachment)
    }
  }
}
