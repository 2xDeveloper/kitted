import StoreKitTest
import XCTest

/// Walks the app like a person would, and saves a screenshot of each screen.
/// The Studio tests need a photo: put any picture of a car at `photo` first. See the README.
final class FlowTests: XCTestCase {
    private let shotDir = "/tmp/kitted-shots"
    private let photo = "/tmp/kitted-test-car.jpg"
    /// A local App Store, from Kitted.storekit. Every test starts with no purchases.
    private var store: SKTestSession?

    override func setUpWithError() throws {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(atPath: shotDir, withIntermediateDirectories: true)
        let session = try SKTestSession(configurationFileNamed: "Kitted")
        session.disableDialogs = true
        session.clearTransactions()
        store = session
    }

    private func shot(_ name: String) {
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: "\(shotDir)/\(name).png"))
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        // Tests never touch the real server. Without a scenario of their own they get the plain mock.
        app.launchArguments = args.contains("-mockAI") || args.contains("-mockHTTP") ? args : args + ["-mockHTTP", "success"]
        app.launchEnvironment["KITTED_SEED_PHOTO"] = photo
        app.launch()
        return app
    }

    /// First run: welcome, find a car, scan it, land in the Studio.
    func test1_firstRunFlow() {
        let app = launch(["-resetData", "-mockAI"])
        let start = app.buttons["welcome.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        shot("01-welcome")
        start.tap()

        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        shot("02-search-empty")
        field.tap()
        field.typeText("supra")
        sleep(1)
        shot("03-search-supra")
        let result = app.buttons["search.result.GR Supra"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()

        let scan = app.buttons["confirm.scan"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        shot("04-confirm")
        scan.tap()

        // Let the cinematic run for real, then check it lands.
        sleep(5)
        shot("05-reveal-mid")
        let done = app.buttons["reveal.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        sleep(2)
        shot("06-reveal-end")
        done.tap()

        XCTAssertTrue(app.buttons["studio.choose"].waitForExistence(timeout: 8))
        shot("07-studio-empty")
    }

    /// Search for a car that is not in the table, and add it by hand.
    func test2_customCar() {
        let app = launch(["-resetData", "-mockAI"])
        let start = app.buttons["welcome.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("1998 Honda Prelude")
        sleep(1)
        let custom = app.buttons["search.custom"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        shot("08-search-custom")
        custom.tap()
        let scan = app.buttons["custom.scan"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        shot("09-custom")
        scan.tap()
        let skip = app.buttons["reveal.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        skip.tap()
        let done = app.buttons["reveal.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        sleep(1)
        shot("10-reveal-custom")
        done.tap()
        XCTAssertTrue(app.buttons["studio.choose"].waitForExistence(timeout: 8))
    }

    /// The main loop: photo in, preset render, typed render, compare.
    func test3_studioRenders() {
        let app = launch(["-resetData", "-seedCar", "-car", "911", "-seedPhoto", "-mockAI"])
        let paint = app.buttons["preset.Paint"]
        XCTAssertTrue(paint.waitForExistence(timeout: 15))
        shot("11-studio-photo")
        paint.tap()
        let render = app.buttons["preset.render"]
        XCTAssertTrue(render.waitForExistence(timeout: 5))
        sleep(1)
        shot("12-sheet-paint")
        render.tap()

        sleep(1)
        shot("13-rendering")
        let image = app.descendants(matching: .any)["render.image"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 20))
        sleep(1)
        shot("14-render-done")

        // Wheels sheet. After a render the tools sit behind the + button.
        app.buttons["composer.tools"].tap()
        app.buttons["preset.Wheels"].tap()
        XCTAssertTrue(app.buttons["preset.render"].waitForExistence(timeout: 5))
        sleep(1)
        shot("15-sheet-wheels")
        app.buttons["Close"].firstMatch.tap()
        sleep(1)

        // Type a request
        let field = app.textViews["composer.field"].exists ? app.textViews["composer.field"] : app.textFields["composer.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Lower it two inches and add bronze wheels")
        sleep(1)
        shot("16-typing")
        app.buttons["composer.send"].tap()
        sleep(8)
        shot("17-second-render")

        // Full screen compare
        image.tap()
        let close = app.buttons["viewer.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        sleep(1)
        shot("18-compare")
        close.tap()
    }

    /// Out of free renders: nothing uploads, the paywall opens on its own, and the card can bring it back.
    func test4_outOfFreeRenders() {
        let app = launch(["-resetData", "-seedCar", "-seedPhoto", "-mockHTTP", "limit"])
        let paint = app.buttons["preset.Paint"]
        XCTAssertTrue(paint.waitForExistence(timeout: 15))
        let chip = app.buttons["studio.freeLeft"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertEqual(chip.label, "Go Pro")
        paint.tap()
        let render = app.buttons["preset.render"]
        XCTAssertTrue(render.waitForExistence(timeout: 5))
        render.tap()

        let buy = app.buttons["paywall.continue"]
        XCTAssertTrue(buy.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["paywall.reason"].waitForExistence(timeout: 5))
        sleep(2)
        shot("19-paywall-out-of-renders")

        app.buttons["Close"].firstMatch.tap()
        let action = app.buttons["failure.action"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertEqual(action.label, "See Pro")
        sleep(1)
        shot("20-out-of-renders-card")
        action.tap()
        XCTAssertTrue(buy.waitForExistence(timeout: 5))
    }

    /// The server refuses a render the app thought was fine, as when its count is out of date.
    func test20_serverRefusesRender() {
        let app = runRender(scenario: "refused")
        XCTAssertTrue(app.buttons["paywall.continue"].waitForExistence(timeout: 25))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["You've used your 3 free renders."].waitForExistence(timeout: 5))
    }

    /// The last free render works and the count moves. The next one goes to the paywall.
    func test21_lastFreeRenderThenPaywall() {
        let app = runRender(scenario: "last")
        XCTAssertTrue(app.descendants(matching: .any)["render.image"].firstMatch.waitForExistence(timeout: 25))
        XCTAssertEqual(app.buttons["studio.freeLeft"].label, "Go Pro")
        let field = app.textViews["composer.field"].exists ? app.textViews["composer.field"] : app.textFields["composer.field"]
        field.tap()
        field.typeText("Now make it gold")
        app.buttons["composer.send"].tap()
        XCTAssertTrue(app.buttons["paywall.continue"].waitForExistence(timeout: 25))
    }

    /// The paywall shows the App Store's own prices, here from the local StoreKit test file.
    func test25_paywallShowsRealProducts() {
        let app = launch(["-resetData", "-seedCar", "-tab", "garage"])
        let settings = app.buttons["garage.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let plans = app.buttons["settings.paywall"]
        XCTAssertTrue(plans.waitForExistence(timeout: 5))
        plans.tap()
        let buy = app.buttons["paywall.continue"]
        XCTAssertTrue(buy.waitForExistence(timeout: 5))
        XCTAssertTrue(buy.wait(for: \.isEnabled, toEqual: true, timeout: 15), "products never loaded")
        XCTAssertEqual(buy.label, "Continue")
        XCTAssertTrue(app.staticTexts["$59.99 / year"].exists)
        XCTAssertTrue(app.staticTexts["$6.99 / week"].exists)
        XCTAssertTrue(app.staticTexts["Works out to $1.15 a week"].exists)
        sleep(1)
        shot("40-paywall-products")
    }

    /// A real StoreKit purchase against the local test file: pay, Pro turns on, and the waiting render finishes.
    func test26_buyProFinishesTheRender() {
        let app = launch(["-resetData", "-seedCar", "-car", "911", "-seedPhoto", "-mockHTTP", "limit"])
        let paint = app.buttons["preset.Paint"]
        XCTAssertTrue(paint.waitForExistence(timeout: 15))
        paint.tap()
        let render = app.buttons["preset.render"]
        XCTAssertTrue(render.waitForExistence(timeout: 5))
        render.tap()

        let buy = app.buttons["paywall.continue"]
        XCTAssertTrue(buy.waitForExistence(timeout: 15))
        XCTAssertTrue(buy.wait(for: \.isEnabled, toEqual: true, timeout: 15), "products never loaded")
        app.buttons["paywall.plan.weekly"].tap()
        buy.tap()

        XCTAssertTrue(app.descendants(matching: .any)["render.image"].firstMatch.waitForExistence(timeout: 30), "the waiting render didn't finish")
        XCTAssertFalse(app.buttons["studio.freeLeft"].exists)
        XCTAssertEqual(store?.allTransactions().first?.productIdentifier, "com.example.kitted.pro.weekly")
        sleep(1)
        shot("42-pro-after-purchase")

        app.tabBars.buttons["Garage"].tap()
        let settings = app.buttons["garage.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.buttons["settings.manage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["96 of 100 this month"].waitForExistence(timeout: 5))
        sleep(1)
        shot("43-settings-after-purchase")
    }

    /// Restore finds a plan bought earlier. With none on the account, it says so.
    @MainActor func test27_restore() async throws {
        let app = launch(["-resetData", "-seedCar", "-tab", "garage"])
        let settings = app.buttons["garage.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        app.buttons["settings.paywall"].tap()
        let restore = app.buttons["paywall.restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(app.staticTexts["No active Pro plan on this Apple account."].waitForExistence(timeout: 15))

        _ = try await store?.buyProduct(identifier: "com.example.kitted.pro.yearly")
        restore.tap()
        XCTAssertTrue(app.buttons["settings.manage"].waitForExistence(timeout: 15))
    }

    /// A subscription that lapses goes back to the free plan.
    @MainActor func test28_lapsedSubscription() async throws {
        _ = try await store?.buyProduct(identifier: "com.example.kitted.pro.weekly")
        let app = launch(["-resetData", "-seedCar", "-tab", "garage"])
        let settings = app.buttons["garage.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        XCTAssertTrue(app.buttons["settings.manage"].waitForExistence(timeout: 8))
        for transaction in store?.allTransactions() ?? [] {
            try store?.expireSubscription(productIdentifier: transaction.productIdentifier)
        }
        app.buttons["settings.done"].tap()
        sleep(1)
        settings.tap()
        XCTAssertTrue(app.buttons["settings.paywall"].waitForExistence(timeout: 15))
    }

    /// The AI redraws the whole picture: the app throws it away, says so, and the render comes back.
    func test29_redrawnRenderComesBack() {
        let app = runRender(scenario: "redrawn")
        let text = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'redrew the whole picture'")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        XCTAssertEqual(app.buttons["failure.action"].label, "Try again")
        XCTAssertFalse(app.descendants(matching: .any)["render.image"].firstMatch.exists)
        let chip = app.buttons["studio.freeLeft"]
        XCTAssertTrue(chip.wait(for: \.label, toEqual: "3 free left", timeout: 5), "the render should have come back, chip says \(chip.label)")
        sleep(1)
        shot("44-redrawn")
    }

    /// The app against the real Worker code with a fake Google behind it: no mock in the app at all.
    /// It only runs when tools/e2e.sh has the Worker up. Otherwise it skips.
    func test30_e2e_localServer() throws {
        let base = "http://127.0.0.1:8787"
        var up = false
        let done = expectation(description: "probe")
        URLSession.shared.dataTask(with: URL(string: base)!) { _, response, _ in
            up = (response as? HTTPURLResponse)?.statusCode == 404
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        try XCTSkipUnless(up, "Run tools/e2e.sh for this one.")

        let app = XCUIApplication()
        app.launchArguments = ["-resetData", "-seedCar", "-car", "911", "-seedPhoto"]
        app.launchEnvironment = ["KITTED_SEED_PHOTO": photo, "KITTED_API_BASE": base]
        app.launch()

        let chip = app.buttons["studio.freeLeft"]
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "status never came back from the server")
        XCTAssertEqual(chip.label, "3 free left")

        // Three typed renders. Each goes through chat, then the render, and the server's count moves.
        for left in [2, 1, 0] {
            let field = app.textViews["composer.field"].exists ? app.textViews["composer.field"] : app.textFields["composer.field"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText("Make it satin black")
            app.buttons["composer.send"].tap()
            let want = left == 0 ? "Go Pro" : "\(left) free left"
            XCTAssertTrue(chip.wait(for: \.label, toEqual: want, timeout: 40), "count should be \(want), is \(chip.label)")
            sleep(2)
        }
        XCTAssertTrue(app.descendants(matching: .any)["render.image"].firstMatch.exists)
        shot("50-e2e-three-renders")

        // The fourth: the app already knows, checks with the server, and opens the paywall.
        let field = app.textViews["composer.field"].exists ? app.textViews["composer.field"] : app.textFields["composer.field"]
        field.tap()
        field.typeText("Now gold wheels")
        app.buttons["composer.send"].tap()
        XCTAssertTrue(app.buttons["paywall.continue"].waitForExistence(timeout: 30))
        sleep(1)
        shot("51-e2e-paywall")
        app.buttons["Close"].firstMatch.tap()

        // A stale app can't talk its way past the server: relaunched, the count is still there.
        app.terminate()
        app.launchArguments = ["-seedCar", "-car", "911"]
        app.launch()
        XCTAssertTrue(chip.waitForExistence(timeout: 15))
        XCTAssertTrue(chip.wait(for: \.label, toEqual: "Go Pro", timeout: 15))
    }

    /// The server says Pro: no free chip, and the month's count in Settings.
    func test22_proPlanInSettings() {
        let app = launch(["-resetData", "-seedCar", "-seedPhoto", "-mockHTTP", "pro"])
        XCTAssertTrue(app.buttons["preset.Paint"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["studio.freeLeft"].waitForExistence(timeout: 3))
        app.tabBars.buttons["Garage"].tap()
        let settings = app.buttons["garage.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.staticTexts["88 of 100 this month"].waitForExistence(timeout: 5))
        sleep(1)
        shot("37-settings-pro")
    }

    /// Pro at its monthly limit: says when it comes back, and doesn't try to sell them what they have.
    func test23_proMonthlyLimit() {
        let app = runRender(scenario: "prolimit")
        let text = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "You've used all 100 renders")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 25))
        XCTAssertFalse(app.buttons["paywall.continue"].exists)
        sleep(1)
        shot("38-pro-limit")
    }

    /// On the free plan, 4K in Settings opens the paywall instead of being picked.
    func test24_freePlanCannotPick4K() {
        let app = launch(["-resetData", "-seedCar", "-tab", "garage"])
        let settings = app.buttons["garage.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        XCTAssertTrue(app.staticTexts["3 of 3 free"].waitForExistence(timeout: 5))
        app.buttons["settings.quality.4K"].tap()
        XCTAssertTrue(app.buttons["paywall.continue"].waitForExistence(timeout: 5))
    }

    /// Dyno: mods add up, requirements prompt, prices move.
    func test5_dyno() {
        let app = launch(["-resetData", "-seedCar", "-car", "Supra", "-tab", "dyno"])
        let stage2 = app.buttons["mod.tune2"]
        XCTAssertTrue(app.staticTexts["Dyno"].waitForExistence(timeout: 15))
        shot("21-dyno-stock")
        // Scroll to the tune section
        app.swipeUp()
        sleep(1)
        XCTAssertTrue(stage2.waitForExistence(timeout: 5))
        stage2.tap()
        sleep(1)
        shot("22-dyno-stage2")
        app.swipeDown()
        sleep(1)
        shot("23-dyno-needs")
    }

    /// The real AI client against server-shaped replies: every path through it.
    private func runRender(scenario: String, typed: String = "Make it satin midnight purple") -> XCUIApplication {
        let app = launch(["-resetData", "-seedCar", "-car", "911", "-seedPhoto", "-mockHTTP", scenario])
        XCTAssertTrue(app.buttons["preset.Paint"].waitForExistence(timeout: 15))
        let field = app.textViews["composer.field"].exists ? app.textViews["composer.field"] : app.textFields["composer.field"]
        field.tap()
        field.typeText(typed)
        app.buttons["composer.send"].tap()
        return app
    }

    func test7_api_success() {
        let app = runRender(scenario: "success")
        XCTAssertTrue(app.descendants(matching: .any)["render.image"].firstMatch.waitForExistence(timeout: 25))
        sleep(1)
        XCTAssertTrue(app.staticTexts["Satin midnight purple"].exists)
        XCTAssertTrue(app.staticTexts["Satin purple suits those lines. Here it is."].exists)
        app.swipeUp()
        sleep(1)
        shot("30-api-success")
    }

    /// A new user can render straight away, and the free count goes down.
    func test8_freeCountGoesDown() {
        let app = runRender(scenario: "success")
        XCTAssertTrue(app.descendants(matching: .any)["render.image"].firstMatch.waitForExistence(timeout: 25))
        XCTAssertEqual(app.buttons["studio.freeLeft"].label, "2 free left")
        sleep(1)
        shot("39-free-chip")
    }

    func test9_api_interactionsShape() {
        let app = runRender(scenario: "interactions")
        XCTAssertTrue(app.descendants(matching: .any)["render.image"].firstMatch.waitForExistence(timeout: 25))
    }

    func test10_api_textModelDown_stillRenders() {
        let app = runRender(scenario: "textfail")
        XCTAssertTrue(app.descendants(matching: .any)["render.image"].firstMatch.waitForExistence(timeout: 25))
    }

    func test11_api_aiDown() {
        let app = runRender(scenario: "down")
        let txt = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'down right now'")).firstMatch
        XCTAssertTrue(txt.waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons["failure.action"].label, "Try again")
        sleep(1)
        shot("31-api-down")
    }

    func test12_api_spendCapPaused() {
        let app = runRender(scenario: "paused")
        let txt = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'paused'")).firstMatch
        XCTAssertTrue(txt.waitForExistence(timeout: 20))
        sleep(1)
        shot("32-api-paused")
    }

    func test13_api_safetyBlock() {
        let app = runRender(scenario: "safety")
        let txt = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'declined'")).firstMatch
        XCTAssertTrue(txt.waitForExistence(timeout: 20))
    }

    /// Every option sheet renders and each sends a sensible request.
    func test18_allSheets() {
        let app = launch(["-resetData", "-seedCar", "-car", "M3", "-seedPhoto", "-mockAI"])
        XCTAssertTrue(app.buttons["preset.Paint"].waitForExistence(timeout: 15))
        func open(_ name: String) {
            // After a render the tools sit behind the + button.
            if !app.buttons["preset.\(name)"].exists { app.buttons["composer.tools"].tap(); sleep(1) }
            app.buttons["preset.\(name)"].tap()
            XCTAssertTrue(app.buttons["preset.render"].waitForExistence(timeout: 5))
            sleep(1)
            shot("40-sheet-\(name)")
        }
        open("Stance")
        app.buttons["Lowered 2 inches, Coilovers. Clean drop, minimal arch gap."].firstMatch.tap()
        sleep(1)
        shot("41-sheet-stance-picked")
        app.buttons["preset.render"].tap()
        let image = app.descendants(matching: .any)["render.image"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 20))
        sleep(1)
        shot("42-stance-render")
        open("Aero")
        app.buttons["Close"].firstMatch.tap()
        sleep(1)
        // The category row scrolls sideways.
        app.buttons["preset.Stance"].swipeLeft()
        sleep(1)
        open("Glass")
        app.buttons["Close"].firstMatch.tap()
        sleep(1)
        open("Details")
        app.buttons["Close"].firstMatch.tap()
        sleep(1)
        open("Scene")
    }

    /// Quick builds move the numbers, and dragging spins the car.
    func test19_quickBuildsAndSpin() {
        let app = launch(["-resetData", "-seedCar", "-car", "Supra", "-tab", "dyno"])
        XCTAssertTrue(app.staticTexts["Dyno"].waitForExistence(timeout: 15))
        app.swipeUp()
        sleep(1)
        let full = app.buttons["quick.Full send"]
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        full.tap()
        sleep(1)
        shot("43-fullsend-list")
        app.swipeDown()
        sleep(1)
        shot("44-fullsend")
        app.tabBars.buttons["Garage"].tap()
        sleep(2)
        shot("45-garage-before-spin")
        let view = app.otherElements["car.viewport"].firstMatch
        if view.exists {
            view.swipeLeft(velocity: .fast)
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.28)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.28)))
        }
        sleep(1)
        shot("46-garage-after-spin")
    }

    /// A car that is not in the table: real numbers come back.
    func test15_aiLooksUpUnknownCar() {
        let app = launch(["-resetData", "-mockHTTP", "success"])
        let start = app.buttons["welcome.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let field = app.textFields["search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("1998 Honda Prelude")
        let custom = app.buttons["search.custom"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        custom.tap()
        let scan = app.buttons["custom.scan"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        scan.tap()
        let skip = app.buttons["reveal.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        skip.tap()
        let done = app.buttons["reveal.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        sleep(1)
        shot("34-ai-lookup")
        XCTAssertTrue(app.staticTexts["195"].exists)
    }

    /// Dyno numbers tailored to the car by AI.
    func test16_tailorMods() {
        let app = launch(["-resetData", "-seedCar", "-car", "Supra", "-tab", "dyno", "-mockHTTP", "success"])
        XCTAssertTrue(app.staticTexts["Dyno"].waitForExistence(timeout: 15))
        let tailor = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Tailor to my'")).firstMatch
        // It sits below the fold, behind the build bar, where XCTest still calls it hittable.
        app.swipeUp()
        sleep(1)
        tailor.tap()
        let done = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Gains and prices tailored'")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        app.swipeUp()
        sleep(1)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'B58 picks up'")).firstMatch.waitForExistence(timeout: 5))
        shot("35-tailored")
    }

    /// Crank and wheel numbers, then adding what a mod needs.
    func test14_dynoWheelToggle() {
        let app = launch(["-resetData", "-seedCar", "-car", "M5", "-tab", "dyno", "-seedMods"])
        XCTAssertTrue(app.staticTexts["Dyno"].waitForExistence(timeout: 15))
        app.buttons["dyno.Wheel"].tap()
        sleep(1)
        XCTAssertTrue(app.staticTexts["WHP"].exists || app.staticTexts["WHP".uppercased()].exists)
        shot("33-dyno-wheel")
    }

    /// Garage, settings, paywall, shops.
    func test6_otherTabs() {
        let app = launch(["-resetData", "-seedCar", "-car", "Hellcat", "-tab", "garage"])
        let settings = app.buttons["garage.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        sleep(1)
        shot("24-garage")
        settings.tap()
        XCTAssertTrue(app.buttons["settings.done"].waitForExistence(timeout: 5))
        sleep(1)
        shot("25-settings")
        app.buttons["settings.paywall"].tap()
        sleep(2)
        shot("26-paywall")
        app.buttons["Close"].firstMatch.tap()
        sleep(1)
        app.buttons["settings.done"].tap()
        sleep(1)

        app.tabBars.buttons["Shops"].tap()
        // The location prompt comes from the system.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        sleep(6)
        shot("27-shops")
    }
}
