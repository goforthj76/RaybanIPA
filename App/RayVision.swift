import Combine
import PhotosUI
import SwiftUI
import Translation

let mint = Color(red: 0.36, green: 0.96, blue: 0.81)
let ink = Color(red: 0.035, green: 0.048, blue: 0.07)
extension View {
  func tile() -> some View {
    padding(16).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 22))
  }
  func kicker() -> some View { font(.caption2.bold()).tracking(1.6).foregroundStyle(.secondary) }
}
@main struct RayVisionApp: App {
  @StateObject private var app = Assistant()
  @Environment(\.scenePhase) var phase
  var body: some Scene {
    WindowGroup {
      Dashboard(a: app, g: app.glasses, v: app.voice)
        .preferredColorScheme(.dark).tint(mint)
        .onOpenURL { app.glasses.callback($0) }
        .onChange(of: phase) { _, new in
          if new == .background {
            app.reset()
            app.glasses.stop()
            app.conversation = false
            if app.result?.mode == .translate { app.result = nil }
          }
        }
    }
  }
}
struct Dashboard: View {
  @ObservedObject var a: Assistant
  @ObservedObject var g: Glasses
  @ObservedObject var v: Voice
  @State var photo: PhotosPickerItem?
  @State var question = ""
  @State var tab = 0
  let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
  var body: some View {
    TabView(selection: $tab) {
      ScrollView {
        VStack(spacing: 18) {
          HStack {
            Image(systemName: "viewfinder").foregroundStyle(mint)
            Text("RayVision").font(.title2.bold())
            Spacer()
            if let battery = g.battery { Text("\(battery)%").font(.caption.monospacedDigit()) }
            Button {
              if g.running {
                a.reset()
                g.stop()
              } else if g.registered {
                g.start()
              } else {
                g.register()
              }
            } label: {
              Label(
                g.running ? "End" : g.registered ? "Connect" : "Pair", systemImage: "eyeglasses")
            }.buttonStyle(.bordered).buttonBorderShape(.capsule)
          }
          preview
          HStack(spacing: 7) {
            ForEach(Mode.allCases) { m in
              Button {
                withAnimation(.snappy) { a.mode = m }
              } label: {
                VStack(spacing: 8) {
                  Image(systemName: m.icon).font(.title3)
                  Text(m.rawValue).font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 74).foregroundStyle(
                  a.mode == m ? ink : .white
                )
                .background(
                  a.mode == m ? mint : Color.white.opacity(0.07),
                  in: RoundedRectangle(cornerRadius: 18))
              }.disabled(a.busy)
            }
          }
          HStack {
            Toggle("Auto scan", isOn: $a.auto).fixedSize().disabled(g.image == nil)
            Spacer()
            Button {
              if v.armed {
                v.halt()
              } else {
                v.armed = true
                v.listen()
              }
            } label: {
              Label(
                v.listening ? "Listening" : v.armed ? "Voice on" : "Voice",
                systemImage: v.armed ? "waveform" : "mic")
            }.buttonStyle(.bordered)
          }.font(.subheadline.bold())
          HStack(spacing: 14) {
            PhotosPicker(selection: $photo, matching: .images) {
              Image(systemName: "photo").frame(width: 42, height: 42)
            }.accessibilityLabel("Scan a photo")
            Button {
              if let frame = g.image { a.scan(frame) }
            } label: {
              Label(a.busy ? "Analyzing…" : "Scan now", systemImage: "viewfinder").bold().frame(
                maxWidth: .infinity
              ).padding(.vertical, 10)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(
              g.image == nil || a.busy)
            Button {
              g.capture()
            } label: {
              Image(systemName: "camera").frame(width: 42, height: 42)
            }.disabled(g.image == nil || a.busy).accessibilityLabel("Capture JPEG and scan")
          }.font(.title3)
          if a.mode == .card { CardEditor(a: a) }
          if a.mode == .translate {
            Button("Start conversation translation") {
              a.reset()
              a.conversation = true
            }.disabled(a.busy)
          }
          if !a.message.isEmpty { Text(a.message).foregroundStyle(.orange).font(.callout) }
          if !v.warning.isEmpty { Text(v.warning).foregroundStyle(.orange) }
          if let scan = a.result {
            VStack(alignment: .leading, spacing: 12) {
              HStack {
                Text("INSIGHT  /  " + a.latency).kicker()
                Spacer()
                Button {
                  v.halt()
                } label: {
                  Image(systemName: "stop.circle")
                }
                Button {
                  a.handle("repeat that")
                } label: {
                  Image(systemName: "speaker.wave.2")
                }
                if scan.mode != .translate {
                  Button {
                    a.save()
                  } label: {
                    Image(
                      systemName: a.saved.contains(where: { $0.id == scan.id })
                        ? "bookmark.fill" : "bookmark")
                  }
                }
              }
              Reading(scan: scan)
              HStack {
                TextField("Ask about this scan", text: $question).textFieldStyle(.roundedBorder)
                Button {
                  a.follow(question)
                  question = ""
                } label: {
                  Image(systemName: "arrow.up.circle.fill").font(.title)
                }.disabled(question.isEmpty || a.busy)
              }
            }.tile()
          }
          Text(v.route + "  ·  " + (a.cloud ? a.backend.rawValue : "On device")).font(.caption)
            .foregroundStyle(.secondary)
        }.padding(18)
      }.background(
        LinearGradient(
          colors: [Color(red: 0.05, green: 0.12, blue: 0.15), ink, ink], startPoint: .topLeading,
          endPoint: .bottomTrailing
        ).ignoresSafeArea()
      )
      .tabItem { Label("Vision", systemImage: "viewfinder") }.tag(0)
      Library(a: a).tabItem { Label("Library", systemImage: "square.stack") }.tag(1)
      Preferences(a: a, v: v).tabItem { Label("Settings", systemImage: "slider.horizontal.3") }.tag(
        2)
    }
    .translationTask(a.translation) { session in await a.runTranslation(session) }
    .onReceive(timer) { _ in if tab == 0 { a.tick() } }
    .onChange(of: tab) { _, value in
      if value != 0 {
        a.auto = false
        v.halt()
      }
    }
    .onChange(of: photo) { _, item in
      Task {
        defer { photo = nil }
        if let data = try? await item?.loadTransferable(type: Data.self),
          let image = UIImage(data: data)
        {
          a.scan(image)
        }
      }
    }
    .sheet(isPresented: $a.conversation, onDismiss: { a.reset() }) { Conversation(a: a, v: v) }
  }
  var preview: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 28).fill(.black.opacity(0.55))
      if let frame = g.image {
        GeometryReader { geo in
          Image(uiImage: frame).resizable().scaledToFill().frame(
            width: geo.size.width, height: geo.size.height
          ).clipped()
        }
      } else {
        VStack(spacing: 10) {
          Image(systemName: "eyeglasses").font(.system(size: 46, weight: .light)).foregroundStyle(
            mint)
          Text(g.running ? "Waiting for video" : "See through your glasses").font(.headline)
          Text("Connect with Meta AI or choose a photo.").font(.caption).foregroundStyle(.secondary)
        }
      }
      if g.image != nil {
        Image(systemName: "viewfinder").font(.system(size: 112, weight: .ultraLight))
          .foregroundStyle(.white.opacity(0.72))
      }
      if a.busy {
        ProgressView().controlSize(.large).padding().background(.ultraThinMaterial, in: Circle())
      }
      VStack {
        HStack {
          Circle().fill(g.image == nil ? .orange : mint).frame(width: 7, height: 7)
          Text(g.status.uppercased()).font(.caption2.bold())
          Spacer()
          Text(a.auto ? "AUTO" : "MANUAL").font(.caption2.monospaced())
        }.padding(14).background(.black.opacity(0.35))
        Spacer()
      }
    }.frame(height: 315).clipShape(RoundedRectangle(cornerRadius: 28)).overlay(
      RoundedRectangle(cornerRadius: 28).stroke(mint.opacity(0.22)))
  }
}
struct Reading: View {
  let scan: Scan
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(scan.title).font(.headline).foregroundStyle(mint)
      Text(scan.answer).textSelection(.enabled)
      if !scan.detail.isEmpty {
        DisclosureGroup("Evidence") { Text(scan.detail).font(.footnote).textSelection(.enabled) }
      }
      ForEach(scan.links, id: \.self) { item in
        Link(item.name, destination: item.url).font(.footnote)
      }
    }
  }
}
struct Library: View {
  @ObservedObject var a: Assistant
  @State var filter = 0
  var items: [Scan] {
    switch filter {
    case 0: return a.recent
    case 1: return a.saved.filter { $0.mode == .deal }
    case 2: return a.saved.filter { $0.mode == .card }
    default: return a.saved
    }
  }
  var body: some View {
    NavigationStack {
      List {
        Picker("Show", selection: $filter) {
          Text("Recent").tag(0)
          Text("Deals").tag(1)
          Text("Cards").tag(2)
          Text("Saved").tag(3)
        }.pickerStyle(.segmented)
        if filter == 2 {
          VStack(alignment: .leading) {
            Text("RAW ESTIMATE · USD").kicker()
            Text(usd(items.compactMap(\.value).reduce(0, +))).font(.largeTitle.bold())
            Text("Priced cards · \(items.compactMap(\.value).count) of \(items.count)").font(
              .caption)
          }
        }
        if items.isEmpty { ContentUnavailableView("No scans here yet", systemImage: "bookmark") }
        ForEach(items) { item in
          VStack(alignment: .leading, spacing: 10) {
            Text(item.date.formatted()).font(.caption).foregroundStyle(.secondary)
            Reading(scan: item)
            if filter == 0 { Button("Save") { a.save(item) } }
          }.padding(.vertical, 8)
        }.onDelete { offsets in
          let ids = offsets.map { items[$0].id }
          if filter == 0 {
            a.recent.removeAll { ids.contains($0.id) }
          } else {
            let remaining = a.saved.filter { !ids.contains($0.id) }
            do {
              try Disk.write(remaining, "saved")
              a.saved = remaining
            } catch { a.message = "Delete failed" }
          }
        }
      }.navigationTitle("Library")
    }
  }
}
let languages = ["en", "es", "fr", "de", "it", "pt", "ja", "ko", "zh-Hans", "ar", "ru", "nl", "hi"]
struct LanguageMenu: View {
  let title: String
  @Binding var code: String
  var body: some View {
    Picker(title, selection: $code) {
      ForEach(languages, id: \.self) { s in
        Text(Locale.current.localizedString(forIdentifier: s) ?? s).tag(s)
      }
    }
  }
}
struct Conversation: View {
  @ObservedObject var a: Assistant
  @ObservedObject var v: Voice
  @State var consent = false
  @Environment(\.dismiss) var dismiss
  var body: some View {
    NavigationStack {
      Form {
        Section("Only with permission") {
          Toggle("Everyone agrees to translation", isOn: $consent).onChange(of: consent) { _, yes in
            if !yes { a.reset() }
          }
          LanguageMenu(title: "Their language", code: $a.source)
          LanguageMenu(title: "My language", code: $a.target)
          Toggle("My reply on phone speaker", isOn: $a.loud)
        }
        Section("Pause after each turn") {
          Button("Listen to them") { a.hear(reply: false) }
          Button("Translate my reply") { a.hear(reply: true) }
        }.disabled(!consent || a.busy || v.listening)
        if v.listening { Text("Listening…") }
        if a.busy { ProgressView() }
        Text(a.turnText).font(.title2)
        Text(v.warning + " " + a.message).foregroundStyle(.orange)
        Button("Stop audio") { v.halt() }
        Text("Turns disappear when you close this screen.").font(.caption)
      }.navigationTitle("Conversation").toolbar { Button("Done") { dismiss() } }
    }
  }
}

struct CardEditor: View {
  @ObservedObject var a: Assistant
  @State var name = ""
  @State var set = ""
  @State var number = ""
  @State var finish = "unknown"
  var body: some View {
    DisclosureGroup("Check a card by hand") {
      VStack(alignment: .leading, spacing: 10) {
        Text("English cards · no vision key needed").font(.caption)
        TextField("Card name", text: $name)
        TextField("Set name", text: $set)
        TextField("Number before slash", text: $number)
        Picker("Printed finish", selection: $finish) {
          ForEach(
            [
              "unknown", "normal", "holofoil", "reverseHolofoil", "1stEditionHolofoil",
              "1stEditionNormal",
            ], id: \.self
          ) { Text($0).tag($0) }
        }
        Button("Look up on Pokémon TCG API") {
          a.manualCard(
            Identification(
              name: name, set: set, number: number, finish: finish, language: "en",
              notes: "Manually entered"))
        }.disabled(a.busy || name.isEmpty || set.isEmpty || number.isEmpty)
      }.textFieldStyle(.roundedBorder).padding(.top)
    }.tile()
  }
}
