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
  func testHomeShortcutsOpenDestinationSheetAndDismissBackToMap() {
    let app = XCUIApplication()
    app.launch()
    app.buttons.containing(.staticText, identifier: "Casa").firstMatch.tap()
    let sheetTitle = app.staticTexts["Configurar Casa"]
    XCTAssertTrue(sheetTitle.waitForExistence(timeout: 6))
    XCTAssertTrue(app.textFields["buscar-destino"].exists)
    app.buttons["Cerrar panel"].tap()
    let mapSearch = app.buttons["buscar-en-mapa"]
    XCTAssertTrue(mapSearch.waitForExistence(timeout: 5))
    mapSearch.tap()
    XCTAssertTrue(app.textFields["buscar-destino"].waitForExistence(timeout: 5))
    app.buttons["Cerrar panel"].tap()
    app.buttons["abrir-panel-destinos"].tap()
    XCTAssertTrue(app.staticTexts["Destinos"].waitForExistence(timeout: 5))
  }

  @MainActor
  func testAccessibilityTextKeepsPrimaryControlsReachable() {
    let app = XCUIApplication()
    app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
                           "-appearance", "Oscuro"]
    app.launch()
    XCTAssertTrue(app.buttons.containing(.staticText, identifier: "Conectar a Ford").firstMatch.waitForExistence(timeout: 8))
    let search = app.buttons.containing(.staticText, identifier: "¿A dónde vamos?").firstMatch
    for _ in 0..<3 where !search.isHittable { app.swipeUp() }
    XCTAssertTrue(search.isHittable)
    attach(app, name: "dynamic-type-inicio")
  }

  @MainActor
  private func attach(_ app: XCUIApplication, name: String) {
    let attachment = XCTAttachment(screenshot: app.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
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
      let screen = tab == "Navegar" ? app.buttons["buscar-en-mapa"] : app.navigationBars[title]
      XCTAssertTrue(screen.waitForExistence(timeout: 5))
      attach(app, name: "\(name)-\(filename)")
    }
  }
}
