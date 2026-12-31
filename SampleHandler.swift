import CoreMedia
import HaishinKit
import RTMPHaishinKit
import ReplayKit
import VideoToolbox

/// Runs in a separate process while the user broadcasts their screen.
final class SampleHandler: RPBroadcastSampleHandler {
  private let appGroup = "group.__APP_ID__"
  private lazy var shared = UserDefaults(suiteName: appGroup)

  private struct Target: Sendable {
    let name: String
    let url: String
    let key: String
  }

  private let mixer = MediaMixer(captureSessionMode: .manual)
  private var names: [String] = []
  private var states: [String] = []
  private var connections: [Int: RTMPConnection] = [:]
  private let stateLock = NSLock()

  private var compositor: Compositor?
  private var overlayURL: URL?
  private var overlayDate: Date?
  private var timer: DispatchSourceTimer?
  private let lock = NSLock()
  private var muted = false

  // One consumer per media type keeps frames in order. Old frames are dropped if we fall behind.
  private var videoInput: AsyncStream<CMSampleBuffer>.Continuation?
  private var audioInput: AsyncStream<CMSampleBuffer>.Continuation?
  private var tasks: [Task<Void, Never>] = []

  override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
    let saved = shared?.array(forKey: "targets") as? [[String: String]] ?? []
    let targets = saved.compactMap { item -> Target? in
      guard let name = item["name"], let url = item["url"], let key = item["key"], !key.isEmpty
      else { return nil }
      return Target(name: name, url: url, key: key)
    }
    guard let shared, !targets.isEmpty,
      let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    else {
      fail("Open Screen Live, turn on a platform, enter its stream key and tap Go live first.")
      return
    }

    let portrait = shared.bool(forKey: "portrait")
    let longSide = shared.integer(forKey: "longSide")
    let shortSide = shared.integer(forKey: "shortSide")
    let width = portrait ? shortSide : longSide
    let height = portrait ? longSide : shortSide
    let bitrate = shared.integer(forKey: "bitrate")

    compositor = Compositor(width: width, height: height)
    overlayURL = folder.appendingPathComponent("overlay.png")
    names = targets.map(\.name)
    states = targets.map { _ in "connecting" }
    publishStatus()
    startTimer()

    let (video, videoContinuation) = AsyncStream.makeStream(
      of: CMSampleBuffer.self, bufferingPolicy: .bufferingNewest(2))
    let (audio, audioContinuation) = AsyncStream.makeStream(
      of: CMSampleBuffer.self, bufferingPolicy: .bufferingNewest(50))
    videoInput = videoContinuation
    audioInput = audioContinuation

    tasks.append(Task { [mixer] in
      var mixerSettings = await mixer.videoMixerSettings
      mixerSettings.mode = .passthrough
      await mixer.setVideoMixerSettings(mixerSettings)
      await mixer.startRunning()
      for await sample in video { await mixer.append(sample) }
    })
    tasks.append(Task { [mixer] in
      for await sample in audio { await mixer.append(sample) }
    })
    for (index, target) in targets.enumerated() {
      tasks.append(Task { [weak self] in
        guard let self else { return }
        await publish(target, index: index, width: width, height: height, bitrate: bitrate)
      })
    }
  }

  /// Streams to one platform and reconnects up to five times if the connection drops.
  private func publish(_ target: Target, index: Int, width: Int, height: Int, bitrate: Int) async {
    var attempts = 0
    while !Task.isCancelled {
      let connection = RTMPConnection()
      let stream = RTMPStream(connection: connection)
      setConnection(connection, index: index)
      do {
        var videoSettings = await stream.videoSettings
        videoSettings.videoSize = CGSize(width: width, height: height)
        videoSettings.bitRate = bitrate
        videoSettings.profileLevel = kVTProfileLevel_H264_Main_AutoLevel as String
        try await stream.setVideoSettings(videoSettings)
        await stream.setVideoInputBufferCounts(3)

        let events = await connection.status  // subscribe first so no event is missed
        _ = try await connection.connect(target.url)
        _ = try await stream.publish(target.key)
        await mixer.addOutput(stream)
        attempts = 0
        update(index, "live")

        for await status in events
        where status.code == RTMPConnection.Code.connectClosed.rawValue {
          break
        }
      } catch {
        // Fall through to the retry below.
      }
      await mixer.removeOutput(stream)
      try? await connection.close()
      if Task.isCancelled { return }

      attempts += 1
      if attempts > 5 { break }
      update(index, "reconnecting")
      try? await Task.sleep(nanoseconds: 5_000_000_000)
    }
    if Task.isCancelled { return }
    update(index, "failed (check the URL and stream key)")
  }

  private func setConnection(_ connection: RTMPConnection, index: Int) {
    stateLock.lock()
    connections[index] = connection
    stateLock.unlock()
  }

  private func update(_ index: Int, _ state: String) {
    stateLock.lock()
    states[index] = state
    let allFailed = states.allSatisfy { $0.hasPrefix("failed") }
    stateLock.unlock()
    if allFailed {
      fail("Could not stream to any platform. Check the server URLs and stream keys.")
    } else {
      publishStatus()
    }
  }

  /// First line: overall state. Then one line per platform.
  private func publishStatus() {
    stateLock.lock()
    defer { stateLock.unlock() }
    let overall = ["live", "reconnecting"].first { states.contains($0) } ?? "connecting"
    let lines = zip(names, states).map { "\($0): \($1)" }
    setStatus(([overall] + lines).joined(separator: "\n"))
  }

  override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
    switch sampleBufferType {
    case .video:
      lock.lock()
      let frame = autoreleasepool { compositor?.compose(sampleBuffer) }
      lock.unlock()
      if let frame { videoInput?.yield(frame) }
    case .audioMic:
      if !muted, CMSampleBufferDataIsReady(sampleBuffer) { audioInput?.yield(sampleBuffer) }
    default:
      break  // phone/game audio is not included
    }
  }

  override func broadcastFinished() {
    cleanUp()
    setStatus("idle")
    // Give the servers a moment to receive a proper goodbye before iOS ends the process.
    stateLock.lock()
    let open = Array(connections.values)
    stateLock.unlock()
    let done = DispatchSemaphore(value: 0)
    Task {
      for connection in open { try? await connection.close() }
      done.signal()
    }
    _ = done.wait(timeout: .now() + 2)
  }

  /// Once a second: report that we are alive and pick up overlay or mute changes.
  private func startTimer() {
    let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    timer.schedule(deadline: .now(), repeating: 1)
    timer.setEventHandler { [weak self] in
      guard let self else { return }
      shared?.set(Date().timeIntervalSince1970, forKey: "heartbeat")
      muted = shared?.bool(forKey: "muted") ?? false
      guard let overlayURL,
        let date = try? FileManager.default.attributesOfItem(atPath: overlayURL.path)[.modificationDate] as? Date,
        date != overlayDate
      else { return }
      overlayDate = date
      lock.lock()
      compositor?.setOverlay(contentsOf: overlayURL)
      lock.unlock()
    }
    timer.resume()
    self.timer = timer
  }

  private func setStatus(_ value: String) {
    shared?.set(value, forKey: "status")
  }

  private func cleanUp() {
    timer?.cancel()
    timer = nil
    videoInput?.finish()
    audioInput?.finish()
    tasks.forEach { $0.cancel() }
    tasks = []
  }

  private func fail(_ message: String) {
    cleanUp()
    setStatus("error: \(message)")
    finishBroadcastWithError(
      NSError(domain: "ScreenLive", code: 1, userInfo: [NSLocalizedFailureReasonErrorKey: message]))
  }
}
