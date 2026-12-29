import Testing
import Foundation
@testable import PRPilotModels

@Test func theGatewayIsOffByDefaultOnPort8776() {
    #expect(Settings.default.gatewayEnabled == false)
    #expect(Settings.default.gatewayPort == 8776)
}

@Test func settingsStoredBeforeTheGatewayExistedStillDecode() throws {
    var object = try JSONSerialization.jsonObject(
        with: JSONEncoder().encode(Settings.default)
    ) as! [String: Any]
    object.removeValue(forKey: "gatewayEnabled")
    object.removeValue(forKey: "gatewayPort")

    let stripped = try JSONSerialization.data(withJSONObject: object)
    let recovered = try JSONDecoder().decode(Settings.self, from: stripped)

    #expect(recovered.gatewayEnabled == false)
    #expect(recovered.gatewayPort == 8776)
}

@Test func theGatewaySettingsSurviveARoundTrip() throws {
    var settings = Settings.default
    settings.gatewayEnabled = true
    settings.gatewayPort = 9001

    let data = try JSONEncoder().encode(settings)
    let recovered = try JSONDecoder().decode(Settings.self, from: data)

    #expect(recovered.gatewayEnabled)
    #expect(recovered.gatewayPort == 9001)
}

@Test func anEditTakesOnlyTheFieldsItChanged() {
    var opened = Settings.default
    opened.ghPath = "/old/gh"
    opened.coordinatorAuto = true
    var edited = opened
    edited.usageWarningPercent = 70
    edited.ghPath = nil
    edited.maxLiveAgentSessions = 3
    edited.reviewRequestQueries = [DiscoveryQuery(text: "org:o", allowUnscoped: true)]
    var current = opened
    current.coordinatorAuto = false
    current.pollIntervalSeconds = 300
    current.gitPath = "/new/git"

    current.apply(editFrom: opened, to: edited)

    #expect(current.usageWarningPercent == 70)
    #expect(current.ghPath == nil)
    #expect(current.maxLiveAgentSessions == 3)
    #expect(current.reviewRequestQueries == edited.reviewRequestQueries)
    #expect(current.coordinatorAuto == false)
    #expect(current.pollIntervalSeconds == 300)
    #expect(current.gitPath == "/new/git")
}

@Test func theGatewayBindsLoopbackByDefault() {
    #expect(Settings.default.gatewayBindScope == .loopback)
}

@Test func settingsStoredBeforeTheBindScopeExistedDefaultToLoopback() throws {
    var object = try JSONSerialization.jsonObject(
        with: JSONEncoder().encode(Settings.default)
    ) as! [String: Any]
    object.removeValue(forKey: "gatewayBindScope")

    let stripped = try JSONSerialization.data(withJSONObject: object)
    let recovered = try JSONDecoder().decode(Settings.self, from: stripped)

    #expect(recovered.gatewayBindScope == .loopback)
}

@Test func theBindScopeSurvivesARoundTrip() throws {
    var settings = Settings.default
    settings.gatewayBindScope = .tailnet

    let data = try JSONEncoder().encode(settings)
    let recovered = try JSONDecoder().decode(Settings.self, from: data)

    #expect(recovered.gatewayBindScope == .tailnet)
}

@Test func promptingFromThePhoneIsOffByDefault() {
    #expect(Settings.default.gatewayAllowPrompts == false)
}

@Test func settingsStoredBeforePromptingExistedDefaultToOff() throws {
    var object = try JSONSerialization.jsonObject(
        with: JSONEncoder().encode(Settings.default)
    ) as! [String: Any]
    object.removeValue(forKey: "gatewayAllowPrompts")

    let stripped = try JSONSerialization.data(withJSONObject: object)
    let recovered = try JSONDecoder().decode(Settings.self, from: stripped)

    #expect(recovered.gatewayAllowPrompts == false)
}
