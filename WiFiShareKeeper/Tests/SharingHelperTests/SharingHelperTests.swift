import XCTest
@testable import SharingHelper

private struct Fixture {
    var nat: [String: Any] = ["Enabled": 1, "PrimaryInterface": ["Device": "en7"],
                              "PrimaryService": "service-A", "SharingDevices": ["en9"],
                              "AirPort": ["Enabled": 0]]
    var hardware: Hardware? = Hardware(devices: ["en7", "en9"], radios: ["en9"])
    var map: Any? = ["ExternalInterfaces": [["ExternalInterface": "en7", "InternalInterfaces": ["bridge42"]]]]
    var inventory: String? = """
    en7: flags=1<UP> mtu 1500
        status: active
    en9: flags=1<UP> mtu 1500
        status: inactive
    """
    var ready = true

    static let bridge = """
    bridge42: flags=1<UP> mtu 1500
        Configuration:
        member: ap23 flags=0<>
    """
    static let ap = "ap23: flags=1<UP> mtu 1500\n    status: active"

    func read() -> Sample {
        probe(nat: nat, hardware: { hardware }, map: { map }, inventory: { inventory }, ready: { _ in ready })
    }
}

final class SharingHelperTests: XCTestCase {
    func testOnlyMappedActiveAPIsHealthy() {
        var f = Fixture()
        f.inventory! += "\n" + Fixture.bridge + "\n" + Fixture.ap
        f.ready = false
        XCTAssertEqual(f.read(), .healthy)
        f.map = ["ExternalInterfaces": [["ExternalInterface": "en8", "InternalInterfaces": ["bridge42"]]]]
        XCTAssertEqual(f.read(), .pending)
    }

    func testInactiveAPAndAbsentMap() {
        var f = Fixture()
        f.inventory! += "\n" + Fixture.bridge + "\n" + Fixture.ap.replacingOccurrences(of: " active", with: " inactive")
        XCTAssertEqual(f.read().token, "missing")
        f.map = ["ExternalInterfaces": []]
        XCTAssertEqual(f.read().token, "missing")
        f.ready = false
        XCTAssertEqual(f.read(), .pending)
    }

    func testUnknownEvidenceDoesNotTrigger() {
        var f = Fixture()
        f.inventory! += "\n" + Fixture.bridge
        XCTAssertEqual(f.read(), .pending)
        f.inventory! += "\nap23: flags=1<UP> mtu 1500\n    status: unknown"
        XCTAssertEqual(f.read(), .pending)
        f.inventory = nil
        XCTAssertEqual(f.read(), .pending)
        f = Fixture()
        f.map = nil
        XCTAssertEqual(f.read(), .pending)
        f.map = ["ExternalInterfaces": [["ExternalInterface": "en7"]]]
        XCTAssertEqual(f.read(), .pending)
        f = Fixture()
        f.hardware = nil
        XCTAssertEqual(f.read(), .pending)
        f = Fixture()
        f.nat.removeValue(forKey: "PrimaryService")
        XCTAssertEqual(f.read(), .pending)
    }

    func testExplicitlyDisabledOrNotSharingWifi() {
        var f = Fixture()
        f.nat["SharingDevices"] = ["en7"]
        XCTAssertEqual(f.read(), .disabled)
        f.nat = ["Enabled": 0]
        f.hardware = nil
        XCTAssertEqual(f.read(), .disabled)
        f.nat = [:]
        XCTAssertEqual(f.read(), .pending)
    }

    func testRecoverRequestsOnlyForSameMissingPath() {
        var f = Fixture()
        let first = f.read()
        XCTAssertEqual(first.token, "missing")
        var waits = 0
        var requests = 0
        func attempt(_ second: Sample, _ accepted: Bool = true) -> Recovery {
            var samples = [first, second, .healthy]
            return recover(sample: { samples.removeFirst() }, wait: { _ in waits += 1 }, request: {
                requests += 1
                return accepted
            })
        }
        for state in [Sample.disabled, .pending, .healthy] {
            XCTAssertEqual(attempt(state), .skipped(state))
        }
        f.nat["PrimaryService"] = "service-B"
        XCTAssertEqual(attempt(f.read()), .changed)
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(attempt(first), .recovered)
        XCTAssertEqual(attempt(first, false), .requestFailed)
        XCTAssertEqual(waits, 7)
        XCTAssertEqual(requests, 2)
    }

    func testRetriesWhenFirstRequestDidNotStartAP() {
        let missing = Fixture().read()
        var samples = [missing, missing, missing, missing, .healthy]
        var requests = 0
        let result = recover(sample: { samples.removeFirst() }, wait: { _ in }, request: {
            requests += 1
            return true
        })
        XCTAssertEqual(requests, 2)
        XCTAssertTrue(samples.isEmpty, "A notification must be followed by a live check")
        XCTAssertEqual(result, .recovered)
    }

    func testStopsIfUserChangesSharing() {
        let first = Fixture().read()
        var changed = Fixture()
        changed.nat["PrimaryService"] = "service-B"
        for next in [Sample.disabled, .pending, changed.read()] {
            var samples = [first, first, next]
            var requests = 0
            let result = recover(sample: { samples.removeFirst() }, wait: { _ in }, request: {
                requests += 1
                return true
            })
            XCTAssertEqual(result, next == changed.read() ? .changed : .skipped(next))
            XCTAssertEqual(requests, 1)
        }
    }

    func testPersistentFailureIsBounded() {
        var requests = 0
        let result = recover(sample: Fixture().read, wait: { _ in }, request: {
            requests += 1
            return true
        })
        XCTAssertEqual(result, .stillMissing)
        XCTAssertEqual(requests, 2)
    }

    func testNoRetryUnlessMissing() {
        for state in [Sample.healthy, .pending, .disabled] {
            let result = recover(sample: { state }, wait: { _ in XCTFail("unexpected wait") }, request: {
                XCTFail("unexpected notification")
                return false
            })
            XCTAssertEqual(result, .skipped(state))
        }
    }
}
