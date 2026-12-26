import XCTest

@testable import RayLogic

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif
final class Checks: XCTestCase {
  func offer(_ source: String, _ price: Double, _ name: String = "Acme X20 Blue") -> Offer {
    Offer(
      title: name, source: source, extracted_price: price, link: "https://example.com",
      product_link: nil, second_hand_condition: nil)
  }
  func compare(_ list: [Offer], _ price: Double? = 50) -> Scan {
    comparison(list, brand: "Acme", model: "X20", variant: "Blue", price: price, threshold: 15)
  }
  func testMedian() {
    let s = compare([offer("Amazon", 90), offer("Target", 110), offer("Target", 130)])
    XCTAssertEqual(s.discount, 50)
    XCTAssertEqual(s.links.count, 2)
    XCTAssertTrue(s.answer.contains("Incredible"))
  }
  func testNoRating() {
    for name in [
      "Acme X200 Blue", "Acme X20 Red", "case for Acme X20 Blue", "Acme X20 Blue refurbished",
    ] {
      XCTAssertNil(compare([offer("Amazon", 100), offer("Target", 90, name)]).discount)
    }
    XCTAssertNil(compare([offer("Amazon", 100), offer("Walmart", 20)]).discount)
    XCTAssertNil(compare([offer("Amazon", 100), offer("Walmart", 90)], nil).discount)
  }
  func testFiveRatings() {
    for (price, rating) in [
      (49.0, "Incredible"), (65, "Great"), (80, "Decent"), (100, "Normal"), (115, "Overpriced"),
    ] {
      XCTAssertTrue(
        compare([offer("Amazon", 100), offer("Target", 100)], price).answer.hasPrefix(rating))
    }
  }
  func testBudget() throws {
    var budget = Ledger()
    try budget.reserve(0.02, limit: 0.02, month: "a")
    XCTAssertThrowsError(try budget.reserve(0.01, limit: 0.02, month: "a"))
    try budget.reserve(0.01, limit: 0.02, month: "b")
    XCTAssertEqual(budget.calls, 1)
    XCTAssertThrowsError(try budget.reserve(-1, limit: 10, month: "b"))
  }
  func testIntent() {
    XCTAssertEqual(Intent.parse("Scan this Pokémon card", .deal), .scan(.card))
    XCTAssertEqual(Intent.parse("How much is this worth?", .lens), .scan(.deal))
    XCTAssertEqual(Intent.parse("Stop scanning", .card), .stop)
    XCTAssertEqual(Intent.parse("Start deal mode", .lens), .mode(.deal))
    XCTAssertEqual(Intent.parse("Translate what I'm looking at", .lens), .scan(.translate))
    XCTAssertEqual(Intent.parse("Is there a cheaper one?", .lens), .follow)
  }
  func testSet() {
    XCTAssertEqual(setCode("Base Set"), "base1")
    XCTAssertEqual(setCode("Base Set 2"), "base4")
    XCTAssertNil(setCode("Unknown mock set"))
  }
  func testDirect() async throws {
    guard ProcessInfo.processInfo.environment["LIVE"] != nil else {
      throw XCTSkip("Optional integration")
    }
    let cards = try await catalog("Charizard", set: "Base Set", number: "4", key: "")
    XCTAssertEqual(cards.first?.name, "Charizard")
  }
  func testScene() {
    XCTAssertFalse(changed([2, 4], [1, 3]))
    XCTAssertTrue(changed([255, 100], [1, 1]))
  }
  func testVariant() throws {
    let card = try JSONDecoder().decode(
      Card.self,
      from: Data(
        #"{"name":"Sample","number":"4","set":{"name":"Mock","releaseDate":"2000"},"tcgplayer":{"prices":{"holofoil":{"market":2.50},"normal":{"market":1}}}}"#
          .utf8))
    func value(_ finish: String, _ set: String = "Mock", _ lang: String = "en") -> Double? {
      valuation(
        [card], name: "Sample", set: set, number: "4", finish: finish, language: lang, notes: ""
      ).value
    }
    XCTAssertEqual(value("holofoil"), 2.5)
    XCTAssertNil(value("reverseHolofoil"))
    XCTAssertNil(value("unknown"))
    XCTAssertNil(value("normal", "Other"))
    XCTAssertNil(value("normal", "Mock", "ja"))
  }
  func testRealSchema() throws {
    guard let path = ProcessInfo.processInfo.environment["TCG_SAMPLE"] else {
      throw XCTSkip("Optional live sample")
    }
    struct Sample: Decodable { let data: Card }
    let record = try JSONDecoder().decode(
      Sample.self, from: Data(contentsOf: URL(fileURLWithPath: path))
    ).data
    XCTAssertEqual(record.name, "Charizard")
    XCTAssertEqual(record.number, "4")
    XCTAssertNotNil(record.tcgplayer?.prices?["holofoil"]?.market)
  }
  func testMock() async throws {
    struct Mock: VisualProvider {
      func identify(_ jpeg: Data?, question: String, evidence: String) async throws
        -> Identification
      { Identification(kind: "product", brand: "Acme", model: "X20") }
    }
    let response = try await Mock().identify(nil, question: "test", evidence: "")
    XCTAssertEqual(response.model, "X20")
  }
}
