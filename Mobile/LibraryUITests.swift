import XCTest

final class LibraryUITests: XCTestCase {
    func testSignedOutLoginMethods() {
        let app = XCUIApplication()
        app.launchArguments = ["-sync.endpoint","https://medcore-qa.local:54381","-AppleLanguages","(zh-Hans)"]
        app.launch()
        XCTAssertTrue(app.textFields["邮箱"].waitForExistence(timeout:15))
        XCTAssertTrue(app.secureTextFields["密码"].exists)
        XCTAssertTrue(app.buttons["通过 Apple 登录"].isEnabled)
        app.buttons["验证码"].tap()
        XCTAssertTrue(app.textFields["六位验证码"].exists)
        XCTAssertTrue(app.buttons["发送验证码"].isEnabled)
        XCTAssertFalse(app.buttons["私人云空间"].exists)
    }

    func testEnglishLoginLabels() {
        let app = XCUIApplication()
        // -study.language 通过 NSArgumentDomain 覆盖 @AppStorage 默认值。
        app.launchArguments = ["-sync.endpoint", "https://medcore-qa.local:54381",
                               "-AppleLanguages", "(en)", "-study.language", "en"]
        app.launch()
        XCTAssertTrue(app.textFields["Email"].waitForExistence(timeout: 20), "英文登录页应显示 Email")
        XCTAssertTrue(app.buttons["Sign in with Apple"].exists || app.staticTexts["Sign in with Apple"].exists,
                      "英文界面应显示 Sign in with Apple")
        XCTAssertTrue(app.secureTextFields["Password"].exists, "默认应为密码模式")
        // 分段控件的子元素在不同系统版本上暴露类型不一致，按索引点击更稳。
        let segments = app.segmentedControls.firstMatch.buttons
        XCTAssertTrue(segments.count >= 2, "应有两个登录方式分段")
        segments.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["Send code"].waitForExistence(timeout: 5), "验证码模式应显示 Send code")
    }

    func testPrivateLibraryRestore() throws { try checkLibrary(pageNumber: 2, fontSize: 21) }
    func testEditReadingProgress() throws { try checkLibrary(pageNumber: 2, fontSize: 21, edit: true) }
    func testRestoreEditedProgress() throws { try checkLibrary(pageNumber: 3, fontSize: 22) }

    private func checkLibrary(pageNumber: Int, fontSize: Int, edit: Bool = false) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        
        app.launchArguments = ["-sync.endpoint","https://medcore-qa.local:54381","-AppleLanguages","(zh-Hans)"]
        app.launch()
        if app.textFields["邮箱"].waitForExistence(timeout:4) {
            let email = app.textFields["邮箱"]
            email.tap(); email.typeText("simulator@example.com")
            let password = app.secureTextFields["密码"]
            password.tap(); password.typeText("DisposableSimPassword1")
            app.buttons["登录"].tap()
        }
        let tab = app.buttons["私人云空间"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout:25),app.debugDescription)
        tab.tap()
        let book = app.buttons["验收教材.pdf"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout:25),app.debugDescription)
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '书目字号' AND label CONTAINS %@",String(fontSize))).firstMatch.exists, app.debugDescription)
        for value in ["深色","名称降序"] {
            let setting = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@ OR value == %@",value,value)).firstMatch
            XCTAssertTrue(setting.exists,app.debugDescription)
        }
        if edit {
            app.steppers.firstMatch.buttons.element(boundBy: 1).tap()
            XCTAssertTrue(app.staticTexts["已同步"].waitForExistence(timeout: 10))
        }
        book.tap()
        let page = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS '第 \(pageNumber) / 3 页'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout:15),app.debugDescription)
        if edit {
            app.buttons["下一页"].tap()
            XCTAssertTrue(app.staticTexts["第 \(pageNumber + 1) / 3 页"].waitForExistence(timeout:5))
        }
        app.buttons["完成"].tap()
        let image = app.buttons["验收图片.png"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout:10)); image.tap()
        XCTAssertTrue(app.images["私人图片预览"].waitForExistence(timeout:15),app.debugDescription)
        app.buttons["完成"].tap()
    }
}
