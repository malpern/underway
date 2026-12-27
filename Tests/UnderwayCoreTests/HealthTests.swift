import Testing
@testable import UnderwayCore

private func well() -> Health {
    var health = Health()
    (health.cloud, health.hasMac, health.isTold, health.showing, health.opened) = (.fine, true, true, .card, true)
    return health
}

@Test func aWorkingPhoneSaysSo() {
    #expect(well().isFine)
    var health = well(); health.showing = .none; health.isBusy = true
    #expect(health.isFine && health.advice.contains("on its way"))
}

@Test func eachFaultIsNamed() {
    let faults: [(String, (inout Health) -> Void)] = [
        ("iCloud", { $0.cloud = .noAccount }), ("connection", { $0.cloud = .offline }), ("your Mac", { $0.hasMac = false }),
        ("Settings", { $0.isAllowed = false }), ("reach this iPhone", { $0.isTold = false }), ("can’t be read", { $0.opened = false }),
    ]
    for (says, breaks) in faults {
        var health = well(); breaks(&health)
        #expect(!health.isFine && health.advice.contains(says))
    }
}

@Test func anOldUnreadableCardIsNoFaultOnceItIsGone() {
    var health = well(); health.opened = false; health.showing = .none
    #expect(health.isFine)
}
