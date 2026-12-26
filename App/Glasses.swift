import MWDATCamera
import MWDATCore
import SwiftUI

@MainActor final class Glasses: ObservableObject {
  @Published var image: UIImage?
  @Published var status = "Offline"
  @Published var battery: Int?
  @Published var registered = false
  @Published var running = false
  var onPhoto: ((UIImage) -> Void)?
  private var session: DeviceSession?
  private var camera: MWDATCamera.Camera?
  private let tokens = ListenerTokenBag()
  private var epoch = UUID()
  private var retries = 0
  private var pending = false
  private var ready = false
  init() {
    #if LIVECONTAINER
    status = "Guest · photo input"
    #else
    configure()
    #endif
  }
  private func configure() {
    do {
      try Wearables.configure()
      ready = true
      Task {
        for await state in Wearables.shared.registrationStateStream() {
          registered = state == .registered
          if !registered {
            stop()
            status = String(describing: state)
          } else if !running {
            status = "Ready to connect"
          }
        }
      }
    } catch { status = error.localizedDescription }
  }
  func register() {
    if !ready { configure() }
    guard ready else { return }
    if Wearables.shared.registrationState == .registered { registered = true; start(); return }
    Task {
      do { try await Wearables.shared.startRegistration() } catch {
        status = error.localizedDescription
      }
    }
  }
  func callback(_ url: URL) {
    guard ready, url.scheme == "rayvision" else { return }
    Task {
      do { _ = try await Wearables.shared.handleUrl(url) } catch {
        status = error.localizedDescription
      }
    }
  }
  func stop() {
    epoch = UUID()
    running = false
    pending = false
    tokens.clear()
    camera?.stop()
    camera = nil
    session?.stop()
    session = nil
    image = nil
    battery = nil
    status = "Offline"
  }
  func start(_ attempt: Int = 0) {
    guard registered else { return }
    stop()
    running = true
    retries = attempt
    status = "Connecting"
    let id = epoch
    Task {
      do {
        let w = Wearables.shared
        if try await w.checkPermissionStatus(.camera) != .granted {
          guard attempt == 0, try await w.requestPermission(.camera) == .granted else {
            if epoch == id {
              stop()
              status = "Camera permission required"
            }
            return
          }
        }
        guard epoch == id else { return }
        let s = try w.createSession(deviceSelector: AutoDeviceSelector(wearables: w))
        session = s
        s.errorPublisher.listen { [weak self] error in
          Task { @MainActor in self?.lost(id, String(describing: error)) }
        }.store(in: tokens)
        let states = s.stateStream()
        try s.start()
        for await state in states {
          guard epoch == id else { return }
          if state == .stopped {
            lost(id, "Session ended")
            return
          }
          if state == .started && camera == nil {
            guard
              let c = try s.addCamera(
                config: StreamConfiguration(videoCodec: .raw, resolution: .medium, frameRate: 7))
            else {
              lost(id, "Camera busy")
              return
            }
            camera = c
            w.deviceForIdentifier(s.deviceId)?.addDeviceStateListener { [weak self] value in
              Task { @MainActor in if self?.epoch == id { self?.battery = value.batteryLevel } }
            }.store(in: tokens)
            battery = w.deviceForIdentifier(s.deviceId)?.batteryLevel
            c.stream.videoFramePublisher.listen { [weak self] frame in
              guard let picture = frame.makeUIImage() else { return }
              Task { @MainActor in
                guard let self, self.epoch == id else { return }
                self.image = picture
                self.retries = 0
              }
            }.store(in: tokens)
            c.stream.statePublisher.listen { [weak self] state in
              Task { @MainActor in
                guard let self, self.epoch == id else { return }
                self.status = String(describing: state).capitalized
                if state != .streaming { self.image = nil }
                if state == .stopped { self.lost(id, "Stream ended") }
              }
            }.store(in: tokens)
            c.stream.errorPublisher.listen { [weak self] error in
              Task { @MainActor in self?.lost(id, String(describing: error)) }
            }.store(in: tokens)
            c.stream.photoDataPublisher.listen { [weak self] photo in
              let data = photo.data
              Task { @MainActor in
                guard let self, self.epoch == id, self.pending else { return }
                self.pending = false
                if let shot = UIImage(data: data) { self.onPhoto?(shot) }
              }
            }.store(in: tokens)
            c.stream.start()
          }
        }
      } catch { lost(id, String(describing: error)) }
    }
  }
  private func lost(_ id: UUID, _ reason: String) {
    guard epoch == id else { return }
    let next = retries + 1
    stop()
    status = reason
    guard next <= 3 else { return }
    let marker = epoch
    running = true
    Task {
      try? await Task.sleep(for: .seconds(next * 2))
      if epoch == marker && running && UIApplication.shared.applicationState == .active {
        start(next)
      }
    }
  }
  func capture() {
    guard !pending, let camera else { return }
    pending = camera.stream.capturePhoto(format: .jpeg)
    if !pending {
      status = "Capture unavailable"
      return
    }
    let id = epoch
    Task {
      try? await Task.sleep(for: .seconds(10))
      if epoch == id && pending {
        pending = false
        status = "Photo timed out"
      }
    }
  }
}
