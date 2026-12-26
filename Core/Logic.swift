import Foundation

struct Issue: LocalizedError {
  var errorDescription: String?
  init(_ message: String) { errorDescription = message }
}
enum Mode: String, CaseIterable, Codable, Identifiable {
  case lens = "Lens"
  case deal = "Deals"
  case card = "Cards"
  case translate = "Translate"
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .lens: return "viewfinder"
    case .deal: return "tag"
    case .card: return "rectangle.stack"
    case .translate: return "character.bubble"
    }
  }
}
enum Intent: Equatable {
  case ignore
  case scan(Mode)
  case mode(Mode)
  case auto, stop, repeatLast, save, conversation, follow
  static func parse(_ phrase: String, _ current: Mode) -> Intent {
    let s = phrase.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    if s.contains("stop") { return .stop }
    if s.contains("repeat") { return .repeatLast }
    if s.contains("save this") { return .save }
    if s.contains("conversation") { return .conversation }
    if s.contains("scan everything") || s.contains("start scanning") { return .auto }
    if [
      "tell me more", "resell", "cheaper", "that one", "what about", "how does it",
      "how much is it",
    ].contains(where: s.contains) {
      return .follow
    }
    let m: Mode
    if s.contains("pokemon") || s.contains("card") {
      m = .card
    } else if s.contains("translat") {
      m = .translate
    } else if s.contains("deal") || s.contains("worth") || s.contains("cost") || s.contains("price")
      || s.contains("buy")
    {
      m = .deal
    } else if s.contains("scan this") || s.contains("scan it") {
      m = current
    } else if [
      "what", "where", "how", "identify", "explain", "look", "history", "lens mode", "vision",
    ].contains(where: s.contains) {
      m = .lens
    } else {
      return .ignore
    }
    return s.contains("mode") ? .mode(m) : .scan(m)
  }
}
func changed(_ a: [UInt8], _ b: [UInt8]) -> Bool {
  guard !a.isEmpty else { return false }
  if a.count != b.count { return true }
  return zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } > 17 * a.count
}
func usd(_ n: Double) -> String { String(format: "$%.2f", n) }
func words(_ s: String) -> [String] {
  s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
}
struct LinkItem: Codable, Hashable {
  var name: String
  var url: URL
}
struct Scan: Codable, Identifiable {
  var id = UUID()
  var date = Date()
  var mode: Mode
  var title: String
  var answer: String
  var detail = ""
  var links: [LinkItem] = []
  var value: Double?
  var discount: Double?
  var paid: Double?
  var identity: String { mode.rawValue + title.lowercased() }
}
struct Offer: Decodable {
  let title: String
  let source: String
  let extracted_price: Double?
  let link: String?
  let product_link: String?
  let second_hand_condition: String?
  func matches(_ brand: String, _ model: String, _ variant: String) -> Bool {
    let tokens = Set(words(title))
    let wanted = words(brand + " " + model + " " + variant)
    let excluded: Set<String> = [
      "used", "refurbished", "renewed", "compatible", "case", "cover", "parts", "replacement",
      "for", "bundle", "preowned", "broken", "damaged", "replica", "reconditioned", "accessory",
      "unlocked", "rental",
    ]
    return second_hand_condition == nil && (extracted_price ?? 0) > 0 && !words(brand).isEmpty
      && model.count >= 3 && model.contains(where: \.isNumber) && Set(wanted).isSubset(of: tokens)
      && tokens.isDisjoint(with: excluded.subtracting(wanted))
  }
}
func comparison(
  _ offers: [Offer], brand: String, model: String, variant: String, price: Double?,
  threshold: Double
) -> Scan {
  let priority = [
    "amazon", "walmart", "target", "best buy", "kohl", "costco", "sam's club", "ebay",
  ]
  var sellers = Set<String>()
  let matches = offers.filter { $0.matches(brand, model, variant) }.sorted {
    ($0.extracted_price ?? 0) < ($1.extracted_price ?? 0)
  }.filter { offer in
    let source = offer.source.lowercased()
    guard
      let key = priority.first(where: {
        source == $0 || source.hasPrefix($0 + " ") || source.hasPrefix($0 + ".")
      })
    else { return false }
    return sellers.insert(key).inserted
  }
  let prices = matches.compactMap(\.extracted_price)
  let name = [brand, model, variant].joined(separator: " ")
  var scan = Scan(
    mode: .deal, title: name, answer: "Need matching offers from at least two retailers.",
    paid: price)
  for item in matches {
    let label = item.source + " · " + usd(item.extracted_price ?? 0) + " · " + item.title
    scan.detail += label + "\n"
    if let url = URL(string: item.link ?? item.product_link ?? ""), url.scheme == "https" {
      scan.links.append(LinkItem(name: label, url: url))
    }
  }
  guard prices.count >= 2, let first = prices.first, let last = prices.last else { return scan }
  guard last <= first * 1.6 else {
    scan.answer = "Prices vary too widely. Check the version and package size."
    return scan
  }
  let median = (prices[(prices.count - 1) / 2] + prices[prices.count / 2]) / 2
  scan.answer = "Median asking price \(usd(median)). Show the shelf price for a rating."
  guard let price, price > 0 else { return scan }
  let delta = 100 * (1 - price / median)
  let rating =
    delta + 1e-8 >= threshold + 30
    ? "Incredible deal"
    : delta + 1e-8 >= threshold + 15
      ? "Great deal"
      : delta + 1e-8 >= threshold ? "Decent deal" : delta < -5 ? "Overpriced" : "Normal price"
  scan.discount = delta
  scan.answer =
    "\(rating). \(usd(price)) is \(Int(abs(delta).rounded())) percent \(delta >= 0 ? "below" : "above") the \(usd(median)) median. Lowest listing \(usd(first))."
  return scan
}
struct Card: Decodable {
  struct Series: Decodable {
    let name: String
    let releaseDate: String
  }
  struct Market: Decodable {
    struct Quote: Decodable { let market: Double? }
    let prices: [String: Quote]?
    let updatedAt: String?
    let url: String?
  }
  let name: String
  let number: String
  let set: Series
  let rarity: String?
  struct Europe: Decodable {
    struct Prices: Decodable {
      let avg7: Double?
      let avg30: Double?
    }
    let prices: Prices?
    let updatedAt: String?
  }
  let cardmarket: Europe?
  let tcgplayer: Market?
}
func valuation(
  _ cards: [Card], name: String, set: String, number: String, finish: String, language: String,
  notes: String
) -> Scan {
  let results = cards.filter {
    words($0.name) == words(name) && words($0.set.name) == words(canonicalSet(set))
      && $0.number.lowercased() == number.lowercased()
  }
  var scan = Scan(
    mode: .card, title: "\(name) · \(set) #\(number) · \(finish)",
    answer: "Show the name, set symbol, edition and number closer.",
    detail: language + " · " + notes)
  guard language.lowercased() == "en", results.count == 1, let card = results.first else {
    return scan
  }
  let market = card.tcgplayer
  scan.detail +=
    "\n\(card.set.releaseDate) · \(card.rarity ?? "Rarity unknown")\nTCGplayer · \(market?.updatedAt ?? "Undated")"
  if let prices = card.cardmarket?.prices, let week = prices.avg7, let month = prices.avg30 {
    scan.detail += String(format: "\nCardmarket · all finishes · 7d €%.2f / 30d €%.2f", week, month)
  }
  if let raw = market?.url, let url = URL(string: raw), url.scheme == "https" {
    scan.links = [.init(name: "TCGplayer", url: url)]
  }
  for (key, q) in (market?.prices ?? [:]).sorted(by: { $0.key < $1.key }) {
    if let p = q.market, p > 0 { scan.detail += "\n\(key) · \(usd(p))" }
  }
  guard let amount = market?.prices?[finish]?.market, amount > 0, finish != "unknown" else {
    scan.answer = "Found \(name). Check the finish and edition. No confirmed value."
    return scan
  }
  scan.value = amount
  scan.answer = "\(name), \(set). If \(finish), raw market estimate \(usd(amount))."
  return scan
}
struct Ledger: Codable {
  var period = ""
  var spent = 0.0
  var calls = 0
  mutating func reserve(_ amount: Double, limit: Double, month: String) throws {
    if month != period { self = Ledger(period: month) }
    guard amount > 0, spent + amount <= limit + 0.00000001 else {
      throw Issue("Estimated monthly limit reached. Check Settings.")
    }
    spent += amount
    calls += 1
  }
}
