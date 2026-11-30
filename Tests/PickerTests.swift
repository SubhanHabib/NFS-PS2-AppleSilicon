import XCTest

final class PickerTests: XCTestCase {
    private func openBrowser(_ app: XCUIApplication) {
        let browser = app.buttons["Browser"]
        XCTAssertTrue(browser.waitForExistence(timeout: 20), app.debugDescription)
        browser.tap()
    }

    private func importViaFiles(_ app:XCUIApplication,name:String) {
        if !app.buttons["Choose disc image"].exists { openBrowser(app) }
        app.buttons["Choose disc image"].tap()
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
        app.launchEnvironment["TOUCH_PAD"]="1"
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
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeRight
        }
        wait(for:[reached],timeout:extended ? 14400:1200)
        let shot=XCTAttachment(screenshot:XCUIScreen.main.screenshot());shot.name="Hot Pursuit 2 race via Files";shot.lifetime = .keepAlways;add(shot)
        if !extended {
            let controls=XCTestExpectation(description:"Guest received gas, brake, left, right and both sticks")
            let observer=Unmanaged.passUnretained(controls).toOpaque()
            let controlsEvent="org.nfsrecomp.ps2.test.touch-controls" as CFString
            CFNotificationCenterAddObserver(center,observer,{ _,pointer,_,_,_ in
                if let pointer { Unmanaged<XCTestExpectation>.fromOpaque(pointer).takeUnretainedValue().fulfill() }
            },controlsEvent,nil,.deliverImmediately)
            defer { CFNotificationCenterRemoveObserver(center,observer,CFNotificationName(controlsEvent),nil) }
            XCTAssertGreaterThan(app.frame.width,app.frame.height)
            for label in ["L1","L2","R1","R2","Up","Down","Select","Start","L3","R3","Back △","Help ○","Menu"] {
                XCTAssertTrue(app.buttons[label].exists,label)
            }
            XCTAssertLessThan(app.buttons["Left"].frame.midX,app.frame.midX)
            XCTAssertGreaterThan(app.buttons["Gas ×"].frame.midX,app.frame.midX)
            XCTAssertLessThan(app.buttons["Start"].frame.midY,app.buttons["Menu"].frame.midY)
            for label in ["Gas ×","Left","Right","Brake □"] {
                let control=app.buttons[label]
                XCTAssertTrue(control.exists)
                control.press(forDuration:1.2)
            }
            for x in [0.22,0.58] {
                let start=app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:0.73))
                let end=app.coordinate(withNormalizedOffset:CGVector(dx:x+0.12,dy:0.59))
                start.press(forDuration:0.2,thenDragTo:end)
            }
            wait(for:[controls],timeout:10)
            let after=XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            after.name="After touch acceleration, steering and braking"
            after.lifetime = .keepAlways
            add(after)
            app.buttons["Start"].press(forDuration:0.25)
            let pause=XCTAttachment(screenshot:app.screenshot())
            pause.name="Start on the PS3 layout"
            pause.lifetime = .keepAlways
            add(pause)
            app.buttons["Menu"].tap()
            XCTAssertTrue(app.buttons["Return to game"].waitForExistence(timeout:5))
            app.buttons["Return to game"].tap()
        }
        if withFixture {
            app.buttons["Menu"].tap()
            app.buttons["Library"].tap()
            app.terminate()
            app.launch()
            openBrowser(app)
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
    func testPALDiscPreviews() throws {
        try verifyRetailLibrary(includeHotPursuit:false)
    }
    func testFourRetailDiscs() throws {
        try verifyRetailLibrary(includeHotPursuit:true)
    }
    func testFourInstalledRetailDiscs() throws {
        try verifyRetailLibrary(includeHotPursuit:true,alreadyInstalled:true)
    }
    private func verifyRetailLibrary(includeHotPursuit:Bool,alreadyInstalled:Bool=false) throws {
        let app=XCUIApplication()
        app.launchArguments += ["--picker-test"]
        app.launchEnvironment["TOUCH_PAD"]="1"
        app.launchEnvironment["NFS_PS2_PAL_PREVIEW"]="1"
        app.launch()
        var titles=[("PAL1","Underground (Europe, Australia)"),("PAL2","Underground 2 (Europe, Australia)"),("PAL3","Most Wanted (Europe)")]
        if includeHotPursuit { titles.insert(("Owner","Hot Pursuit 2 (USA)"),at:0) }
        for (file,title) in titles {
            let reached=XCTestExpectation(description:"Rendered "+title)
            let observer=Unmanaged.passUnretained(reached).toOpaque()
            let center=CFNotificationCenterGetDarwinNotifyCenter(), event="org.nfsrecomp.ps2.test.pal-preview" as CFString
            CFNotificationCenterAddObserver(center,observer,{ _,ptr,_,_,_ in
                if let ptr { Unmanaged<XCTestExpectation>.fromOpaque(ptr).takeUnretainedValue().fulfill() }
            },event,nil,.deliverImmediately)
            defer { CFNotificationCenterRemoveObserver(center,observer,CFNotificationName(event),nil) }
            if alreadyInstalled {
                if !app.buttons["Choose disc image"].exists { openBrowser(app) }
                let play=app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Play "+title)).firstMatch
                XCTAssertTrue(play.waitForExistence(timeout:10))
                play.tap()
            } else {
                importViaFiles(app,name:file)
            }
            XCUIDevice.shared.orientation = .landscapeRight
            wait(for:[reached],timeout:300)
            let screenshot=XCTAttachment(screenshot:XCUIScreen.main.screenshot());screenshot.name=title;screenshot.lifetime = .keepAlways;add(screenshot)
            app.buttons["Menu"].tap()
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout:5))
            app.buttons["Library"].tap()
            openBrowser(app)
            XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Play "+title)).firstMatch.waitForExistence(timeout:10))
        }
        app.terminate();app.launch()
        openBrowser(app)
        for (_,title) in titles {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Play "+title)).firstMatch.waitForExistence(timeout:10))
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
        openBrowser(app)
        let play = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Play PS2SDK diagnostic'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout:5))
        play.tap()
        XCTAssertTrue(state.waitForExistence(timeout:10))
        XCTAssertTrue(state.label.contains("Steering 1"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '0 misses'")).firstMatch.exists)
    }
}
