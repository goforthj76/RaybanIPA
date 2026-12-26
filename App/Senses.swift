import AVFoundation
import CoreLocation
import NaturalLanguage
import Speech
import SwiftUI
import Vision

struct Sight {
  let text: String
  let codes: [String]
  let jpeg: Data
  let label: String
  static func inspect(_ input: UIImage) async throws -> Sight {
    try await Task.detached(priority: .userInitiated) {
      let size = input.size
      let scale = min(1, 1280 / max(size.width, size.height))
      let rect = CGRect(
        origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
        input.draw(in: rect)
      }
      guard let cg = image.cgImage, let data = image.jpegData(compressionQuality: 0.72) else {
        throw Issue("Image unavailable")
      }
      let ocr = VNRecognizeTextRequest()
      ocr.automaticallyDetectsLanguage = true
      let codes = VNDetectBarcodesRequest()
      let labels = VNClassifyImageRequest()
      try VNImageRequestHandler(cgImage: cg).perform([ocr, codes, labels])
      let text =
        ocr.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
      return Sight(
        text: text, codes: codes.results?.compactMap { $0.payloadStringValue } ?? [], jpeg: data,
        label: labels.results?.first(where: { $0.confidence > 0.55 })?.identifier ?? "")
    }.value
  }
  static func pixels(_ image: UIImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 256)
    guard let cg = image.cgImage else { return [] }
    bytes.withUnsafeMutableBytes { buf in
      let ctx = CGContext(
        data: buf.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
      ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 16))
    }
    return bytes
  }
}

@MainActor final class Voice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
  @Published var armed = false
  @Published var listening = false
  @Published var route = "System audio"
  @Published var warning = ""
  var command: ((String) -> Void)?
  private let synth = AVSpeechSynthesizer()
  var speaking: Bool { synth.isSpeaking }
  private let engine = AVAudioEngine()
  private let audio = AVAudioSession.sharedInstance()
  private var recognition: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?
  private var timer: Task<Void, Never>?
  private var token = UUID()
  private var tap = false
  private var turn: ((String) -> Void)?
  override init() {
    super.init()
    synth.delegate = self
  }
  func halt() {
    armed = false
    turn = nil
    stopInput()
    synth.stopSpeaking(at: .immediate)
    try? audio.setActive(false, options: .notifyOthersOnDeactivation)
  }
  func stopInput() {
    token = UUID()
    timer?.cancel()
    recognition?.cancel()
    recognition = nil
    engine.stop()
    if tap {
      engine.inputNode.removeTap(onBus: 0)
      tap = false
    }
    listening = false
  }
  func setup(_ loud: Bool) throws {
    try audio.setCategory(
      .playAndRecord, mode: .default, options: [.allowBluetooth, .allowBluetoothA2DP])
    try audio.setActive(true)
    try audio.overrideOutputAudioPort(loud ? .speaker : .none)
    if !loud, let mic = audio.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
      try? audio.setPreferredInput(mic)
    }
    route = audio.currentRoute.outputs.map { $0.portName }.joined(separator: ", ")
  }
  func speak(_ text: String, _ language: String = "en-US", loud: Bool = false) {
    stopInput()
    synth.stopSpeaking(at: .immediate)
    do { try setup(loud) } catch {
      warning = error.localizedDescription
      return
    }
    let u = AVSpeechUtterance(string: text)
    u.voice = AVSpeechSynthesisVoice(language: language)
    synth.speak(u)
  }
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    Task { @MainActor in
      guard !self.synth.isSpeaking else { return }
      try? self.audio.overrideOutputAudioPort(.none)
      if self.armed {
        self.listen()
      } else {
        try? self.audio.setActive(false, options: .notifyOthersOnDeactivation)
      }
    }
  }
  func listen(_ locale: String = "en-US", once: ((String) -> Void)? = nil) {
    stopInput()
    synth.stopSpeaking(at: .immediate)
    turn = once
    warning = ""
    let id = token
    Task {
      let auth = await withCheckedContinuation { c in
        SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
      }
      let mic = await AVAudioApplication.requestRecordPermission()
      guard id == token else { return }
      guard auth == .authorized, mic,
        let r = SFSpeechRecognizer(locale: Locale(identifier: locale)),
        r.supportsOnDeviceRecognition, r.isAvailable
      else {
        warning = "Allow speech and mic access. On-device language required."
        halt()
        return
      }
      recognizer = r
      do {
        try setup(false)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
          throw Issue("No microphone route")
        }
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
          request.append(buffer)
        }
        tap = true
        engine.prepare()
        try engine.start()
        listening = true
        recognition = r.recognitionTask(with: request) { [weak self] result, error in
          let phrase = result?.bestTranscription.formattedString
          let final = result?.isFinal == true
          Task { @MainActor in
            guard let self, self.token == id else { return }
            if let phrase, !phrase.isEmpty {
              self.timer?.cancel()
              self.timer = Task {
                try? await Task.sleep(for: .milliseconds(final ? 0 : 1050))
                guard !Task.isCancelled, id == self.token else { return }
                let handler = self.turn ?? self.command
                self.turn = nil
                self.stopInput()
                handler?(phrase)
              }
            } else if error != nil {
              self.warning = "Listening ended. Tap to resume."
              self.halt()
            }
          }
        }
      } catch {
        warning = error.localizedDescription
        halt()
      }
    }
  }
}

@MainActor final class Locality: NSObject, ObservableObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  @Published var city = ""
  @Published var warning = ""
  private var requested = false
  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyKilometer
  }
  func locate() {
    requested = true
    warning = ""
    if manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    } else if manager.authorizationStatus == .authorizedWhenInUse
      || manager.authorizationStatus == .authorizedAlways
    {
      manager.requestLocation()
    } else {
      warning = "Allow approximate location in iPhone Settings."
    }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if requested && manager.authorizationStatus != .notDetermined { locate() }
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    warning = "City unavailable"
    requested = false
  }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let last = locations.last, requested else { return }
    requested = false
    Task {
      let places = try? await CLGeocoder().reverseGeocodeLocation(last)
      city = places?.first?.locality ?? ""
      if city.isEmpty { warning = "City unavailable" }
    }
  }
}
