import XCTest
import CairnPieces

final class DeepwellLinkTests: XCTestCase {
    func testItemLinkUsesDeepwellSchemeAndItemID() {
        let url = DeepwellLink.itemURL(itemID: "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(url?.absoluteString, "deepwell://item/11111111-1111-1111-1111-111111111111")
    }

    func testItemLinkIsNilForBlankID() {
        XCTAssertNil(DeepwellLink.itemURL(itemID: "  "))
    }
}
