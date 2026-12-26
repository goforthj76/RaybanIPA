import SwiftUI

struct Credentials: View {
  let name: String
  @State var token = ""
  @State var outcome = ""
  var body: some View {
    HStack {
      SecureField(name, text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
      Button("Save") {
        do {
          try Vault.save(name, token)
          outcome = "✓"
        } catch { outcome = "Failed" }
      }
      Text(outcome)
    }.onAppear { token = Vault.read(name) }
  }
}
struct Preferences: View {
  @ObservedObject var a: Assistant
  @ObservedObject var v: Voice
  @State var erase = false
  @State var resale = 0.0
  @State var fee = 13.0
  @State var shipping = 0.0
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Toggle("Cloud analysis", isOn: $a.cloud)
          Picker("Vision service", selection: $a.backend) {
            ForEach(Backend.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          if a.backend == .openAI {
            TextField("Model", text: $a.openModel).textInputAutocapitalization(.never)
          } else {
            TextField("Model", text: $a.geminiModel).textInputAutocapitalization(.never)
          }
          Credentials(name: a.backend.rawValue).id(a.backend)
          Credentials(name: "SerpApi")
          Credentials(name: "Pokémon TCG")
        } header: {
          Text("Providers & Keychain")
        } footer: {
          Text(
            "Cloud sends selected images, text, codes and questions to the chosen provider. Shopping and card lookups send product or card details to their services. Automatic scans can make repeated paid calls. Save an empty key to clear it."
          )
        }
        Section("Usage · " + a.ledger.period) {
          LabeledContent("Reserved · \(a.ledger.calls) calls", value: usd(a.ledger.spent))
          ProgressView(value: min(1, a.ledger.spent / max(a.limit, 0.001)))
          amount("Monthly cap", $a.limit)
          amount("Per AI request", $a.unit)
          amount("Per shopping search", $a.searchCost)
          Text(
            "USD estimates you set, including failed requests. Set provider billing limits separately."
          ).font(.caption)
        }
        Section("Lens context") {
          Toggle("Look up names on Wikipedia", isOn: $a.wiki)
          CityControl(locality: a.locality)
          Text(
            "With cloud analysis enabled, Lens can send the next scan’s city to the AI service. Reference lookup sends the identified name to Wikipedia."
          ).font(.caption)
        }
        Section("Alerts") {
          Stepper("Deal from \(Int(a.threshold))% off", value: $a.threshold, in: 5...60, step: 5)
          amount("Max purchase · 0 off", $a.maximum)
          amount("Minimum card alert", $a.minimum)
          Toggle("Rapid scene checks", isOn: $a.rapid)
          Text(
            "Focus on one card at a time. Inspect edition and finish before relying on estimates."
          ).font(.caption)
        }
        Section("Resale calculator · manual") {
          amount("Expected resale", $resale)
          amount("Marketplace fee %", $fee)
          amount("Shipping", $shipping)
          if let cost = a.result?.paid {
            LabeledContent(
              "After \(usd(cost)) purchase", value: usd(resale * (1 - fee / 100) - shipping - cost))
          } else {
            Text("Scan a deal with a visible price first.")
          }
        }
        Section("Translation") {
          LanguageMenu(title: "Translate into", code: $a.target)
          LanguageMenu(title: "Other speaker", code: $a.source)
        }
        Section("Diagnostics") {
          Text(v.route)
          ForEach(Array(a.logs.enumerated()), id: \.offset) { entry in
            Text(entry.element).font(.caption.monospaced())
          }
        }
        Section("Privacy") {
          Button("Erase saved and recent scans", role: .destructive) { erase = true }
          Text(
            "Scan history stays in memory unless saved. Conversations are temporary. Usage counters remain after erasing scans."
          ).font(.caption)
        }
      }.navigationTitle("Settings").confirmationDialog("Erase all scans?", isPresented: $erase) {
        Button("Erase", role: .destructive) { a.clear() }
      }
    }
  }
  func amount(_ title: String, _ binding: Binding<Double>) -> some View {
    HStack {
      Text(title)
      Spacer()
      TextField("USD", value: binding, format: .number.precision(.fractionLength(0...5)))
        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
    }
  }
}

struct CityControl: View {
  @ObservedObject var locality: Locality
  var body: some View {
    if locality.city.isEmpty {
      Button("Use city for next Lens scan") { locality.locate() }
    } else {
      Button("Remove " + locality.city) { locality.city = "" }
    }
    if !locality.warning.isEmpty { Text(locality.warning) }
  }
}
