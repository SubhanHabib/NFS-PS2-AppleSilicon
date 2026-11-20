import XCTest

final class PickerTests: XCTestCase {
    private func importViaFiles(_ app:XCUIApplication,name:String) {
        app.buttons["Choose ISO"].tap()
        continueAfterFailure = false
        let file = app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH[c] %@",name)).firstMatch
        if !file.waitForExistence(timeout:5) {
            let browse = app.buttons["Browse"]
            if browse.exists { browse.tap() }
            let local = app.descendants(matching:.any).matching(NSPredicate(format:"label IN %@",["On My iPhone","On My iPad"])).firstMatch
            if local.waitForExistence(timeout:6) { local.tap() }
            if !file.waitForExistence(timeout:5) {
                let folder=app.cells.matching(NSPredicate(format:"identifier BEGINSWITH 'NFS PS2 Recomps, Container'")).firstMatch
                if folder.exists { folder.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.24)).tap() }
            }
        }
        XCTAssertTrue(file.waitForExistence(timeout:20),app.debugDescription)
        file.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.24)).tap()
        let open = app.buttons["Open"]
        if open.waitForExistence(timeout:1) { open.tap() }
    }

    func testRetailFilesAndDrive() throws { try runRetail(extended:false) }
    func testExtendedRetailDrive() throws { try runRetail(extended:true) }
    func testTwoDiscLibrary() throws { try runRetail(extended:false,withFixture:true) }
    private func runRetail(extended:Bool,withFixture:Bool=false) throws {
        let app=XCUIApplication()
        app.launchArguments += ["--picker-test","--retail-file-test"]
        app.launchEnvironment["NFS_PS2_PAD_REPLAY"]="1"
        app.launchEnvironment["NFS_PS2_CAPTURE_OUTPUT"]="1"
        if extended { app.launchEnvironment["NFS_PS2_LONG_DRIVE"]="1" }
        else { app.launchEnvironment["NFS_PS2_TEST_TOUCH"]="1" }
        let reached=expectation(description:"Native guest reached race capture frame")
        let notification=(extended ? "org.nfsrecomp.ps2.test.long-drive" : "org.nfsrecomp.ps2.test.race-frame") as CFString
        let token=Unmanaged.passUnretained(reached).toOpaque()
        let center=CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(center,token,{ _,observer,_,_,_ in
            if let observer { Unmanaged<XCTestExpectation>.fromOpaque(observer).takeUnretainedValue().fulfill() }
        },notification,nil,.deliverImmediately)
        defer { CFNotificationCenterRemoveObserver(center,token,CFNotificationName(notification),nil) }
        app.launch()
        continueAfterFailure=false
        if withFixture {
            importViaFiles(app,name:"PS2SDK")
            let right=app.buttons["Right"]
            XCTAssertTrue(right.waitForExistence(timeout:20))
            right.tap()
            app.buttons["Save"].tap()
            XCTAssertTrue(app.staticTexts["Diagnostic saved"].exists)
            app.buttons["Library"].tap()
        }
        importViaFiles(app,name:"Owner")
        wait(for:[reached],timeout:extended ? 14400:1200)
        let shot=XCTAttachment(screenshot:XCUIScreen.main.screenshot());shot.name="Hot Pursuit 2 race via Files";shot.lifetime = .keepAlways;add(shot)
        if !extended {
            for label in ["Gas ×","Left","Right","Brake □"] {
                let control=app.buttons[label]
                XCTAssertTrue(control.exists)
                control.press(forDuration:1.2)
            }
            let after=XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            after.name="After touch acceleration, steering and braking"
            after.lifetime = .keepAlways
            add(after)
        }
        if withFixture {
            app.buttons["Library"].tap()
            app.terminate()
            app.launch()
            let playFixture=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Play PS2SDK diagnostic'")).firstMatch
            let playRetail=app.buttons.matching(NSPredicate(format:"label CONTAINS 'Play Hot Pursuit 2'")).firstMatch
            XCTAssertTrue(playFixture.waitForExistence(timeout:10))
            XCTAssertTrue(playRetail.exists)
            playFixture.tap()
            let state=app.staticTexts["frameState"]
            XCTAssertTrue(state.waitForExistence(timeout:10))
            XCTAssertTrue(state.label.contains("Steering 1"))
        }
    }
    func testImportAndReload() throws {
        let app = XCUIApplication()
        app.launchArguments.append("--picker-test")
        app.launch()
        continueAfterFailure=false
        importViaFiles(app,name:"PS2SDK")
        let state = app.staticTexts["frameState"]
        XCTAssertTrue(state.waitForExistence(timeout:10),app.debugDescription)
        let visible = NSPredicate(format:"label CONTAINS 'Metal frame presented'")
        expectation(for:visible,evaluatedWith:state)
        waitForExpectations(timeout:16)
        app.buttons["Right"].tap()
        XCTAssertTrue(state.label.contains("Steering 1"))
        app.buttons["Test sound"].tap()
        XCTAssertTrue(app.staticTexts["Playing SPU2 audio"].exists)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Diagnostic saved"].exists)
        let shot = XCTAttachment(screenshot:app.screenshot())
        shot.name="PS2SDK Metal frame"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
        app.launch()
        let play = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Play PS2SDK diagnostic'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout:5))
        play.tap()
        XCTAssertTrue(state.waitForExistence(timeout:10))
        XCTAssertTrue(state.label.contains("Steering 1"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '0 misses'")).firstMatch.exists)
    }
}
