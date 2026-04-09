import Testing
@testable import SoundCase

@Suite("LocationManager")
struct LocationManagerTests {

    @Test("Initial state has no location")
    func initialState() {
        let manager = LocationManager()
        #expect(manager.latitude == nil)
        #expect(manager.longitude == nil)
        #expect(manager.address == nil)
    }
}
