import AVFoundation
import Flutter
import Speech

/// Thread-safe native iOS on-device speech recognition handler using SFSpeechRecognizer.
/// Serializes all AVAudioEngine & SFSpeechRecognizer lifecycle operations onto a dedicated
/// serial DispatchQueue, guards against mid-session audio route changes, and enforces a
/// 30-second safety timer so the microphone never leaks.
final class SpeechRecognitionHandler: NSObject {
  private let speechQueue = DispatchQueue(label: "com.dartnexuslab.meddayflow.speech")
  private let speechRecognizer = SFSpeechRecognizer(locale: Locale.current)
  private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
  private var recognitionTask: SFSpeechRecognitionTask?
  private let audioEngine = AVAudioEngine()
  private var latestTranscript: String = ""
  private var pendingResult: FlutterResult?
  private var safetyTimer: DispatchSourceTimer?
  private var routeObserver: NSObjectProtocol?
  private var isSessionActive = false

  deinit {
    let observer = routeObserver
    routeObserver = nil
    if let observer = observer {
      NotificationCenter.default.removeObserver(observer)
    }
    safetyTimer?.cancel()
    safetyTimer = nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "startListening":
      startListening(result: result)
    case "stopListening":
      stopListening(result: result)
    default:
      DispatchQueue.main.async {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func startListening(result: @escaping FlutterResult) {
    SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
      guard let self = self, authStatus == .authorized else {
        DispatchQueue.main.async { result(nil) }
        return
      }

      AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
        guard let self = self, granted else {
          DispatchQueue.main.async { result(nil) }
          return
        }
        self.speechQueue.async {
          self.beginAudioSessionOnQueue(result: result)
        }
      }
    }
  }

  private func beginAudioSessionOnQueue(result: @escaping FlutterResult) {
    stopAudioEngineOnQueue()
    latestTranscript = ""
    pendingResult = result

    guard let recognizer = speechRecognizer, recognizer.isAvailable else {
      pendingResult = nil
      DispatchQueue.main.async { result(nil) }
      return
    }

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    if #available(iOS 13.0, *) {
      request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
    }
    recognitionRequest = request

    do {
      let audioSession = AVAudioSession.sharedInstance()
      try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
      try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

      let inputNode = audioEngine.inputNode
      let recordingFormat = inputNode.outputFormat(forBus: 0)
      guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
        throw NSError(
          domain: "SpeechRecognitionHandler",
          code: -1,
          userInfo: [NSLocalizedDescriptionKey: "Invalid audio input format"]
        )
      }

      inputNode.removeTap(onBus: 0)
      inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
        self?.speechQueue.async {
          self?.recognitionRequest?.append(buffer)
        }
      }

      registerRouteChangeObserverOnQueue()
      startSafetyTimerOnQueue()

      audioEngine.prepare()
      try audioEngine.start()
      isSessionActive = true

      recognitionTask = recognizer.recognitionTask(with: request) { [weak self] res, error in
        guard let self = self else { return }
        self.speechQueue.async {
          if let res = res {
            self.latestTranscript = res.bestTranscription.formattedString
          }
          if error != nil || (res?.isFinal ?? false) {
            self.finishRecognitionOnQueue()
          }
        }
      }
    } catch {
      stopAudioEngineOnQueue()
      let cb = pendingResult
      pendingResult = nil
      DispatchQueue.main.async { cb?(nil) }
    }
  }

  private func stopListening(result: @escaping FlutterResult) {
    speechQueue.async { [weak self] in
      guard let self = self else {
        DispatchQueue.main.async { result(nil) }
        return
      }
      self.stopAudioEngineOnQueue()
      let transcript = self.latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
      let payload = transcript.isEmpty ? nil : transcript
      let pending = self.pendingResult
      self.pendingResult = nil
      DispatchQueue.main.async {
        pending?(payload)
        result(payload)
      }
    }
  }

  private func finishRecognitionOnQueue() {
    guard isSessionActive || pendingResult != nil else { return }
    stopAudioEngineOnQueue()
    let transcript = latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
    let payload = transcript.isEmpty ? nil : transcript
    if let pending = pendingResult {
      pendingResult = nil
      DispatchQueue.main.async {
        pending(payload)
      }
    }
  }

  private func registerRouteChangeObserverOnQueue() {
    if let existing = routeObserver {
      NotificationCenter.default.removeObserver(existing)
      routeObserver = nil
    }
    routeObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.routeChangeNotification,
      object: nil,
      queue: nil
    ) { [weak self] notification in
      guard let self = self else { return }
      let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
      let reason = rawReason.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
      if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable || reason == .categoryChange {
        self.speechQueue.async {
          self.finishRecognitionOnQueue()
        }
      }
    }
  }

  private func startSafetyTimerOnQueue() {
    safetyTimer?.cancel()
    let timer = DispatchSource.makeTimerSource(queue: speechQueue)
    timer.schedule(deadline: .now() + 30.0)
    timer.setEventHandler { [weak self] in
      self?.finishRecognitionOnQueue()
    }
    safetyTimer = timer
    timer.resume()
  }

  private func stopAudioEngineOnQueue() {
    isSessionActive = false
    safetyTimer?.cancel()
    safetyTimer = nil

    if let existing = routeObserver {
      NotificationCenter.default.removeObserver(existing)
      routeObserver = nil
    }

    if audioEngine.isRunning {
      audioEngine.stop()
      audioEngine.inputNode.removeTap(onBus: 0)
    }
    recognitionRequest?.endAudio()
    recognitionRequest = nil
    recognitionTask?.cancel()
    recognitionTask = nil

    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}
