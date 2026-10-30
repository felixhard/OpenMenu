import Testing
@testable import WindowSwitcher

@Test func displayTitleFallsBackToAppName() {
    let info = WindowInfo(id: 1, pid: 1, appName: "Safari", bundleID: nil,
                          title: "", bounds: .zero, icon: nil, isMinimized: false)
    #expect(info.displayTitle == "Safari")
}

@Test func displayTitlePrefersTitleWhenPresent() {
    let info = WindowInfo(id: 1, pid: 1, appName: "Safari", bundleID: nil,
                          title: "Apple", bounds: .zero, icon: nil, isMinimized: false)
    #expect(info.displayTitle == "Apple")
}

private let tab: Int64 = 48
private let escape: Int64 = 53
private let letterA: Int64 = 0

@Test func tabWithModifierAdvancesAndIsSwallowed() {
    var handler = SwitcherKeyHandler()
    let result = handler.handle(type: .keyDown, keyCode: tab, flags: .maskCommand)
    #expect(result.action == .advance(1) && result.swallow)
    let back = handler.handle(type: .keyDown, keyCode: tab, flags: [.maskCommand, .maskShift])
    #expect(back.action == .advance(-1))
}

@Test func plainTabPassesThrough() {
    var handler = SwitcherKeyHandler()
    let result = handler.handle(type: .keyDown, keyCode: tab, flags: [])
    #expect(result.action == nil && !result.swallow)
}

@Test func releasingModifierCommitsOnce() {
    var handler = SwitcherKeyHandler()
    _ = handler.handle(type: .keyDown, keyCode: tab, flags: .maskCommand)
    #expect(handler.handle(type: .flagsChanged, keyCode: 55, flags: []).action == .commit)
    #expect(handler.handle(type: .flagsChanged, keyCode: 55, flags: []).action == nil)
}

@Test func escapeCancelsOnlyWhileActive() {
    var handler = SwitcherKeyHandler()
    #expect(handler.handle(type: .keyDown, keyCode: escape, flags: .maskCommand).swallow == false)
    _ = handler.handle(type: .keyDown, keyCode: tab, flags: .maskCommand)
    let result = handler.handle(type: .keyDown, keyCode: escape, flags: .maskCommand)
    #expect(result.action == .cancel && result.swallow)
}

@Test func missedReleaseIsRecoveredByNextKey() {
    var handler = SwitcherKeyHandler()
    _ = handler.handle(type: .keyDown, keyCode: tab, flags: .maskCommand)
    let result = handler.handle(type: .keyDown, keyCode: letterA, flags: [])
    #expect(result.action == .commit && !result.swallow)
}

@Test func offModifierIgnoresEverything() {
    var handler = SwitcherKeyHandler()
    handler.modifier = nil
    let result = handler.handle(type: .keyDown, keyCode: tab, flags: .maskCommand)
    #expect(result.action == nil && !result.swallow)
}

@Test func tapReenabledClosesOnlyIfModifierWasReleased() {
    var handler = SwitcherKeyHandler()
    _ = handler.handle(type: .keyDown, keyCode: tab, flags: .maskCommand)
    #expect(handler.tapReenabled(flags: .maskCommand) == nil)
    #expect(handler.tapReenabled(flags: []) == .cancel)
    #expect(handler.tapReenabled(flags: []) == nil)
}
