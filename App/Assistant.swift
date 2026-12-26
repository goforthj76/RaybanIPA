import AudioToolbox
import NaturalLanguage
import SwiftUI
import Translation

@MainActor final class Assistant: ObservableObject {
  let glasses = Glasses()
  let voice = Voice()
  let locality = Locality()
  @AppStorage("wiki") var wiki = false
  @Published var mode: Mode = .lens
  @Published var auto = false
  @Published var busy = false
  @Published var result: Scan?
  @Published var message = ""
  @Published var logs: [String] = []
  @Published var recent: [Scan] = []
  @Published var saved: [Scan] = Disk.read("saved") ?? []
  @Published var ledger: Ledger = Disk.read("usage") ?? Ledger()
  @Published var conversation = false
  @Published var translation: TranslationSession.Configuration?
  @Published var turnText = ""
  @Published var latency = ""
  @AppStorage("cloud") var cloud = false
  @AppStorage("backend") var backend = Backend.openAI
  @AppStorage("openModel") var openModel = "gpt-4.1-mini"
  @AppStorage("geminiModel") var geminiModel = "gemini-3.8-flash"
  @AppStorage("limit") var limit = 3.0
  @AppStorage("unit") var unit = 0.005
  @AppStorage("searchCost") var searchCost = 0.02
  @AppStorage("threshold") var threshold = 15.0
  @AppStorage("maximum") var maximum = 0.0
  @AppStorage("minimum") var minimum = 10.0
  @AppStorage("target") var target = "en"
  @AppStorage("source") var source = "es"
  @AppStorage("loud") var loud = false
  @AppStorage("rapid") var rapid = false
  private var catalogCache: [String: (Date, [Card])] = [:]
  private var offerCache: [String: (Date, [Offer])] = [:]
  private var pixels: [UInt8] = []
  private var seen: [String: Date] = [:]
  private var previousImage: Data?
  private var work: Task<Void, Never>?
  private var started = Date()
  private var generation = UUID()
  private var translationInput = ""
  private var destination = ""
  private var outLoud = false
  private var spokenLanguage = "en"
  private var lastTick = Date.distantPast
  init() {
    glasses.onPhoto = { [weak self] in self?.scan($0) }
    voice.command = { [weak self] in self?.handle($0) }
  }
  func log(_ line: String) {
    logs = Array((["\(Date().formatted(date:.omitted,time:.standard))  " + line] + logs).prefix(40))
  }
  func reset() {
    generation = UUID()
    work?.cancel()
    translation = nil
    translationInput = ""
    turnText = ""
    busy = false
    auto = false
    voice.halt()
    pixels = []
    previousImage = nil
    message = ""
  }
  func clear() {
    reset()
    recent = []
    saved = []
    result = nil
    seen = [:]
    logs = []
    offerCache = [:]
    catalogCache = [:]
    do { try Disk.write(saved, "saved") } catch { message = "Could not erase saved scans" }
  }
  func save(_ selection: Scan? = nil) {
    guard let item = selection ?? result, item.mode != .translate,
      !saved.contains(where: { $0.id == item.id })
    else { return }
    do {
      try Disk.write([item] + saved, "saved")
      saved.insert(item, at: 0)
      message = "Saved"
    } catch { message = "Save failed" }
  }
  func tick() {
    guard auto, !conversation, !busy, !voiceSpeaking, let image = glasses.image,
      Date().timeIntervalSince(lastTick) >= (rapid ? 1.45 : 4.9)
    else { return }
    lastTick = Date()
    let next = Sight.pixels(image)
    guard changed(next, pixels) else { return }
    pixels = next
    scan(image, automatic: true)
  }
  var voiceSpeaking: Bool { voice.speaking }
  func handle(_ text: String) {
    let intent = Intent.parse(text, mode)
    switch intent {
    case .ignore: if voice.armed { voice.listen() }
    case .stop:
      reset()
      glasses.stop()
    case .repeatLast: voice.speak(result?.answer ?? "No recent answer.", spokenLanguage)
    case .save:
      save()
      voice.speak(message.isEmpty ? "Check the library." : message)
    case .conversation:
      reset()
      conversation = true
    case .auto:
      auto = true
      pixels = []
      voice.speak("Automatic scanning on.")
    case .mode(let m):
      mode = m
      voice.speak(m.rawValue + " mode.")
    case .follow: follow(text)
    case .scan(let m):
      mode = m
      if let frame = glasses.image {
        scan(frame, question: text)
      } else {
        voice.speak("Start the glasses camera first.")
      }
    }
  }
  func reserve(_ price: Double) throws {
    let d = Calendar.current.dateComponents([.year, .month], from: Date())
    try ledger.reserve(price, limit: limit, month: "\(d.year ?? 0)-\(d.month ?? 0)")
    try Disk.write(ledger, "usage")
  }
  func identify(_ image: Data?, _ question: String, _ evidence: String) async throws
    -> Identification
  {
    guard cloud else { throw Issue("Enable cloud analysis for this request.") }
    let key = Vault.read(backend.rawValue)
    guard !key.isEmpty else { throw Issue("Add your \(backend.rawValue) key in Settings.") }
    try reserve(unit)
    let provider: any VisualProvider = Cloud(
      backend: backend, key: key, model: backend == .openAI ? openModel : geminiModel)
    return try await provider.identify(image, question: question, evidence: evidence)
  }
  func follow(_ question: String) {
    guard !busy, let old = result else {
      voice.speak("Scan something first.")
      return
    }
    if question.lowercased().contains("resell") {
      voice.speak(
        old.value.map { "Raw estimate " + usd($0) + ". Deduct fees and shipping." }
          ?? "No verified resale data.")
      return
    }
    if question.lowercased().contains("cheaper"), let first = old.links.first, old.mode == .deal {
      voice.speak("Lowest matching listing. " + first.name)
      return
    }
    busy = true
    started = Date()
    let id = generation
    work = Task {
      do {
        let data = try await identify(
          previousImage, question, old.title + " " + old.answer + " " + old.detail)
        guard generation == id else { return }
        guard let answer = data.answer else { throw Issue("No response") }
        var expanded = old
        expanded.detail = old.answer + "\n" + old.detail
        expanded.answer = answer
        finish(expanded, false, "en")
      } catch { if generation == id { fail(error) } }
    }
  }
  func scan(
    _ image: UIImage, question: String = "Identify and explain briefly.", automatic: Bool = false
  ) {
    guard !busy else { return }
    busy = true
    message = ""
    started = Date()
    let selected = mode
    let id = generation
    work = Task {
      do {
        let sight = try await Sight.inspect(image)
        guard generation == id else { return }
        let evidence = (sight.codes + [sight.text]).joined(separator: "\n")
        if selected == .translate {
          guard !sight.text.isEmpty else { throw Issue("Move closer to the text.") }
          previousImage = nil
          let lang = NLLanguageRecognizer.dominantLanguage(for: sight.text)?.rawValue
          translate(sight.text, from: lang, to: target, external: false)
          return
        }
        var scan = Scan(
          mode: selected, title: sight.label.isEmpty ? selected.rawValue : sight.label,
          answer: sight.label.isEmpty ? "Read the detected text below." : sight.label,
          detail: evidence)
        if cloud {
          let city = selected == .lens ? locality.city : ""
          if selected == .lens { locality.city = "" }
          let info = try await identify(
            sight.jpeg, selected.rawValue + " · " + question,
            evidence + (city.isEmpty ? "" : "\nApproximate city: " + city))
          guard id == generation else { return }
          if selected == .card || (selected == .deal && info.kind == "card") {
            scan = try await card(info)
          } else if selected == .deal {
            scan = try await deal(info, sight)
          } else {
            scan.title = info.name ?? scan.title
            scan.answer = info.answer ?? scan.answer
            scan.detail = (info.notes ?? "") + "\n" + evidence
            if wiki, let name = info.name, let page = try? await reference(name) {
              var url = URLComponents(string: "https://en.wikipedia.org/w/index.php")!
              url.queryItems = [URLQueryItem(name: "title", value: page.title)]
              if let link = url.url {
                scan.links = [LinkItem(name: "Wikipedia · " + page.title, url: link)]
              }
              scan.detail += "\nPossible reference · " + page.extract
            }
          }
        } else if selected != .lens {
          scan.answer = "Local scan only. Enable cloud lookup to check prices."
        } else if sight.label.isEmpty && evidence.isEmpty {
          throw Issue("No clear match. Move closer or enable cloud analysis.")
        }
        guard generation == id else { return }
        if automatic, let date = seen[scan.identity], Date().timeIntervalSince(date) < 180 {
          busy = false
          return
        }
        previousImage = cloud ? sight.jpeg : nil
        finish(scan, automatic, "en")
      } catch { if id == generation { fail(error) } }
    }
  }
  func deal(_ item: Identification, _ sight: Sight) async throws -> Scan {
    guard let brand = item.brand, let model = item.model, !brand.isEmpty, !model.isEmpty,
      Set(words(model)).isSubset(of: words(sight.text))
    else {
      return Scan(
        mode: .deal, title: item.name ?? "Product",
        answer: "Show the printed model code for a comparison.", detail: sight.text)
    }
    let variant = item.variant ?? ""
    let query = [brand, model, variant].joined(separator: " ")
    let price = item.price.flatMap { p -> Double? in
      let printed = usd(p)
      let candidates = sight.text.replacingOccurrences(of: "$ ", with: "$").components(
        separatedBy: .whitespacesAndNewlines
      ).filter { $0.hasPrefix("$") }
      return candidates == [printed] ? p : nil
    }
    if maximum > 0, let price, price > maximum {
      return Scan(mode: .deal, title: query, answer: "Above your spending filter.", paid: price)
    }
    let key = Vault.read("SerpApi")
    guard !key.isEmpty else {
      return Scan(
        mode: .deal, title: query, answer: "Add a SerpApi key for comparisons.", detail: sight.text,
        paid: price)
    }
    let offers: [Offer]
    if let (date, items) = offerCache[query], Date().timeIntervalSince(date) < 600 {
      offers = items
    } else {
      try reserve(searchCost)
      offers = try await shopping(query, key: key)
      try Task.checkCancellation()
      offerCache[query] = (Date(), offers)
    }
    var scan = comparison(
      offers, brand: brand, model: model, variant: variant, price: price, threshold: threshold)
    scan.detail += "\nSeen codes: " + sight.codes.joined(separator: ", ")
    if let prior = saved.first(where: { $0.title == scan.title })?.paid {
      scan.detail += "\nPreviously saved shelf price " + usd(prior)
    }
    return scan
  }
  func manualCard(_ info: Identification) {
    guard !busy else { return }
    busy = true
    auto = false
    started = Date()
    message = ""
    previousImage = nil
    let id = generation
    work = Task {
      do {
        let record = try await card(info)
        if generation == id { finish(record, false, "en") }
      } catch { if generation == id { fail(error) } }
    }
  }
  func card(_ info: Identification) async throws -> Scan {
    guard let name = info.name, let number = info.number, let set = info.set, info.language == "en"
    else {
      return Scan(
        mode: .card, title: info.name ?? "Card",
        answer: "Need the English name, set and number closer.", detail: info.notes ?? "")
    }
    let key = set + name + "#" + number
    let cards: [Card]
    if let (date, items) = catalogCache[key], Date().timeIntervalSince(date) < 3600 {
      cards = items
    } else {
      cards = try await catalog(name, set: set, number: number, key: Vault.read("Pokémon TCG"))
      try Task.checkCancellation()
      catalogCache[key] = (Date(), cards)
    }
    return valuation(
      cards, name: name, set: set, number: number, finish: info.finish ?? "unknown", language: "en",
      notes: info.notes ?? "")
  }
  func finish(_ scan: Scan, _ automatic: Bool, _ language: String) {
    busy = false
    latency = String(format: "%.2f s", Date().timeIntervalSince(started))
    log(scan.mode.rawValue + " · " + latency)
    spokenLanguage = language
    result = scan
    mode = scan.mode
    if scan.mode != .translate { recent = Array(([scan] + recent).prefix(30)) }
    seen[scan.identity] = Date()
    let valuable = scan.mode == .card && (scan.value ?? -1) >= minimum
    if automatic
      && ((scan.mode == .card && !valuable)
        || (scan.mode == .deal && (scan.discount ?? -1) < threshold))
    {
      return
    }
    if valuable { AudioServicesPlaySystemSound(1057) }
    voice.speak(scan.answer, language)
  }
  func fail(_ error: Error) {
    busy = false
    auto = false
    message = error is URLError ? "Network unavailable or timed out." : error.localizedDescription
    log("Scan failed")
    if voice.armed { voice.speak(message) }
  }
  func hear(reply: Bool) {
    let from = reply ? target : source
    let to = reply ? source : target
    voice.listen(from) { [weak self] phrase in
      guard let self, self.conversation else { return }
      self.started = Date()
      self.busy = true
      self.translate(phrase, from: from, to: to, external: reply && self.loud)
    }
  }
  func translate(_ text: String, from: String?, to: String, external: Bool) {
    translationInput = text
    destination = to
    outLoud = external
    if from == to {
      translated(text)
      return
    }
    translation = TranslationSession.Configuration(
      source: from.map { Locale.Language(identifier: $0) }, target: Locale.Language(identifier: to))
  }
  func runTranslation(_ session: TranslationSession) async {
    let id = generation
    do {
      let response = try await session.translate(translationInput)
      if generation == id { translated(response.targetText) }
    } catch {
      if generation == id {
        translation = nil
        fail(error)
      }
    }
  }
  func translated(_ output: String) {
    translation = nil
    busy = false
    if conversation {
      turnText = output
      voice.speak(output, destination, loud: outLoud)
      latency = String(format: "%.2f s", Date().timeIntervalSince(started))
    } else {
      finish(
        Scan(
          mode: .translate, title: "Visual translation", answer: output, detail: translationInput),
        false, destination)
    }
    translationInput = ""
  }
}
