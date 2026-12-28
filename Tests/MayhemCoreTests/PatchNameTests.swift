import XCTest
@testable import MayhemCore

final class PatchNameTests: XCTestCase {
    func testPatchIsShownWithThePlayersNumbering() {
        XCTAssertEqual(PatchName.display("16.24"), "26.24")
        XCTAssertEqual(PatchName.display("15.1"), "25.1")
        XCTAssertEqual(PatchName.display("16.24.1"), "26.24.1")
        XCTAssertEqual(PatchName.display("14.23"), "14.23", "older patches had one numbering")
        XCTAssertEqual(PatchName.display("26.24"), "26.24")
        XCTAssertEqual(PatchName.display("soon"), "soon")
    }
}
