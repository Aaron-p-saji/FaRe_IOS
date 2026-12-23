import SwiftUI
import VisionKit
import Vision
import AVFoundation
import UniformTypeIdentifiers

@main
struct FormaDepthApp: App {
    var body: some Scene {
        WindowGroup { CaptureView() }
    }
}

struct DepthDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
final class Studio: ObservableObject {
    @Published var guide: ScanGuide?
    @Published var frame: Capture?
    @Published var active = false
    @Published var scanning = false
    @Published var pairing: Pairing?
    @Published var note = "Pair with your PC or save a frame on this iPhone."
    @Published var frozen = false { didSet { updateVoice() } }
    @Published var voiceEnabled = false { didSet { updateVoice() } }
    private let speaker = AVSpeechSynthesizer()
    private var lastCue = ""
    private var lastSpeech = Date.distantPast

    private func updateVoice() {
        guard voiceEnabled, active, !frozen, let guide, guide.status != "held" else {
            speaker.stopSpeaking(at: .immediate)
            lastCue = ""
            lastSpeech = .distantPast
            return
        }
        // Drop the changing angle suffix and skip transient alignment checks.
        guard guide.status != "recovering" else { return }
        let phrase = guide.cue.components(separatedBy: " · ")[0]
        guard !phrase.isEmpty, phrase != lastCue,
              Date().timeIntervalSince(lastSpeech) >= 3, !speaker.isSpeaking else { return }
        lastSpeech = Date()
        lastCue = phrase
        let speech = AVSpeechUtterance(string: phrase)
        speech.voice = AVSpeechSynthesisVoice(language: "en-US")
        speaker.speak(speech)
    }
    private let camera = DepthCamera()
    private let link = DepthLink()
    private var generation = 0

    init() {
        camera.onFrame = { [weak self] capture in
            DispatchQueue.main.async {
                guard let self, self.active, !self.frozen else { return }
                self.frame = capture
                self.link.offer(capture.packet)
            }
        }
        camera.onError = { [weak self] message in
            DispatchQueue.main.async { self?.stop(message) }
        }
        link.guide = { [weak self] guide in self?.guide = guide; self?.updateVoice() }
        link.status = { [weak self] message in self?.note = message }
    }

    func begin(scan: Bool) {
        generation += 1
        let attempt = generation
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard generation == attempt else { return }
            guard allowed else {
                note = "Allow Camera in Settings for Forma Depth."
                return
            }
            if scan {
                guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
                    note = "QR scanning is unavailable. Use Save on iPhone."
                    return
                }
                scanning = true
            } else {
                start(nil)
            }
        }
    }

    func start(_ code: Pairing?) {
        frame = nil
        frozen = false
        active = true
        if let code { link.connect(code) } else { note = "On this iPhone only" }
        camera.start()
    }

    func rotate() { camera.rotate() }

    func stop(_ message: String) {
        generation += 1
        active = false
        scanning = false
        pairing = nil
        camera.stop()
        link.disconnect()
        frozen = false
        frame = nil
        note = message
    }

    var cue: String {
        guard let frame else { return "Starting TrueDepth…" }
        guard let cm = frame.centimeters else { return "Center your face" }
        if cm < 25 { return "\(cm) cm · Move back" }
        if cm > 60 { return "\(cm) cm · Move closer" }
        return "\(cm) cm · Hold still"
    }
}

private struct CoveragePanel: View {
    let guide: ScanGuide
    private let names = ["Crown", "Eyes", "Chin"]

    private func color(_ row: Int, _ col: Int) -> Color {
        if guide.target == row * 24 + col { return .red }
        if Array(guide.bands[row])[col] == "1" { return .blue }
        if guide.mode == "face", min(col, 24 - col) > (row == 1 ? 4 : 2) { return .secondary.opacity(0.12) }
        return .orange.opacity(0.42)
    }

    var body: some View {
        VStack(spacing: 7) {
            Text(guide.cue).font(.headline).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(guide.status == "lost" ? Color.orange : Color.primary)
            HStack {
                Text("\(guide.yaw)° · \(guide.frames) views")
                Spacer()
                if guide.mode == "face", let count = guide.routeCount, let remaining = guide.remaining {
                    Text("Face \(count - remaining)/\(count)").bold()
                } else {
                    Text("\(guide.degrees)° / 360°").bold()
                }
            }.font(.subheadline.monospacedDigit())
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 3) {
                    Text(names[row]).font(.caption).frame(width: 44, alignment: .leading)
                    ForEach(0..<24, id: \.self) { col in
                        RoundedRectangle(cornerRadius: 2).fill(color(row, col))
                            .frame(height: 10)
                            .overlay(RoundedRectangle(cornerRadius: 2)
                                .stroke(col == ((guide.yaw + 7) / 15) % 24 ? Color.primary : Color.clear))
                    }
                }
            }
            Text("Blue captured · Orange missing · Red next").font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
    }
}

struct CaptureView: View {
    @StateObject private var studio = Studio()
    @Environment(\.scenePhase) private var phase
    @State private var document: DepthDocument?
    @State private var saving = false
    var body: some View {
        VStack(spacing: studio.guide == nil ? 16 : 8) {
            HStack {
                Text("Forma Depth").font(.title.bold())
                if studio.active {
                    Spacer()
                    Button { studio.voiceEnabled.toggle() } label: {
                        Image(systemName: studio.voiceEnabled ? "speaker.wave.2.fill" : "speaker.slash")
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel(studio.voiceEnabled ? "Mute directions" : "Speak directions")
                }
            }
            if studio.active {
                ZStack {
                    RoundedRectangle(cornerRadius: 20).fill(Color.secondary.opacity(0.09))
                    if let frame = studio.frame {
                        Image(uiImage: frame.image).resizable().scaledToFit()
                    }
                    Ellipse().stroke(.white.opacity(0.8), lineWidth: 1.5)
                        .aspectRatio(0.76, contentMode: .fit).padding(32)
                }.clipShape(RoundedRectangle(cornerRadius: 20))
                if let guide = studio.guide, !studio.frozen {
                    CoveragePanel(guide: guide)
                } else {
                    Text(studio.frozen ? "Frame held" : studio.cue).font(.headline)
                }
            } else {
                Spacer()
                Image(systemName: "faceid").font(.system(size: 100, weight: .thin)).foregroundStyle(.blue)
                Text("Front TrueDepth camera").font(.title3.bold())
                Text("Hold your iPhone upright, about 40 cm from your face. Only pair with a QR code on your own computer.")
                Spacer()
            }
            if studio.guide == nil || studio.frozen {
                Text(studio.note).font(.callout).foregroundStyle(.secondary)
            }
            if studio.active {
                HStack {
                    Button(studio.frozen ? "Resume" : "Hold frame") { studio.frozen.toggle() }
                        .disabled(studio.frame == nil)
                    if studio.frozen {
                        Button("Save file") {
                            if let frame = studio.frame { document = DepthDocument(frame.packet); saving = true }
                        }
                    } else {
                        Button("Rotate 180°") { studio.rotate() }
                    }
                }.buttonStyle(.bordered)
                Button("Stop", role: .destructive) { studio.stop("Camera stopped.") }
            } else {
                Button("Scan desktop QR") { studio.begin(scan: true) }.buttonStyle(.borderedProminent)
                Button("Save on iPhone") { studio.begin(scan: false) }.buttonStyle(.bordered)
            }
            Text(studio.guide == nil ? "Frames include the full camera view and depth." : "Stay seated and follow the live cue. Ask for help with the back.").font(.caption).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center).padding(22).controlSize(.large)
        .sheet(isPresented: $studio.scanning, onDismiss: {
            if let code = studio.pairing {
                studio.pairing = nil
                studio.start(code)
            }
        }) {
            VStack {
                Text("Scan the QR on Forma’s TrueDepth page").font(.headline)
                PairScanner { code in
                    studio.pairing = code
                    if code == nil { studio.note = "Use a fresh Forma QR for a private Wi-Fi address." }
                    studio.scanning = false
                }
                Button("Cancel") { studio.scanning = false }
            }.padding()
        }
        .fileExporter(isPresented: $saving, document: document, contentType: .data,
                      defaultFilename: "Face-\(Int(Date().timeIntervalSince1970)).formadepth") { result in
            if case .failure(let error) = result { studio.note = error.localizedDescription }
            document = nil
        }
        .onChange(of: phase) { value in
            if value == .background { studio.stop("Camera stopped while in background.") }
        }
    }
}

@MainActor
struct PairScanner: UIViewControllerRepresentable {
    let finish: (Pairing?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                recognizesMultipleItems: false)
        let delegate = context.coordinator
        scanner.delegate = delegate
        DispatchQueue.main.async {
            do { try scanner.startScanning() }
            catch { delegate.complete(nil) }
        }
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var finish: ((Pairing?) -> Void)?
        init(finish: @escaping (Pairing?) -> Void) { self.finish = finish }
        func complete(_ pairing: Pairing?) {
            finish?(pairing)
            finish = nil
        }
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let value = code.payloadStringValue {
                    scanner.stopScanning()
                    complete(Pairing.parse(value))
                    return
                }
            }
        }
    }
}
