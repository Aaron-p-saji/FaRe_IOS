import AVFoundation
import CoreImage
import UIKit

struct Capture {
    let packet: Data
    let image: UIImage
    let centimeters: Int?
}

enum CaptureIssue: String, Error {
    case unavailable = "The front TrueDepth camera is unavailable."
    case format = "No compatible TrueDepth color and depth formats were found."
    case calibration = "No synchronized, calibrated depth. Keep your face centered or restart the camera."
}

// All session operations and the synchronizer delegate run on the same queue.
final class DepthCamera: NSObject, AVCaptureDataOutputSynchronizerDelegate {
    private let queue = DispatchQueue(label: "forma.camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let color = AVCaptureVideoDataOutput()
    private let depth = AVCaptureDepthDataOutput()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var sync: AVCaptureDataOutputSynchronizer?
    private var last = 0.0
    private var rotated = false
    private var enabled = false
    private var watchdog: DispatchWorkItem?
    var onFrame: ((Capture) -> Void)?
    var onError: ((String) -> Void)?

    func start() {
        queue.async {
            do {
                try self.configure()
                self.enabled = true
                self.session.startRunning()
                self.checkFrames()
            } catch {
                self.onError?((error as? CaptureIssue)?.rawValue ?? error.localizedDescription)
            }
        }
    }

    func stop() {
        queue.async {
            self.enabled = false
            self.watchdog?.cancel()
            self.session.stopRunning()
        }
    }

    func rotate() { queue.async { self.rotated.toggle() } }

    private func checkFrames() {
        watchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.enabled else { return }
            self.onError?(CaptureIssue.calibration.rawValue)
        }
        watchdog = work
        queue.asyncAfter(deadline: .now() + 8, execute: work)
    }

    private func configure() throws {
        if sync != nil { return }
        guard let camera = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
        else { throw CaptureIssue.unavailable }
        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for item in session.inputs { session.removeInput(item) }
        for item in session.outputs { session.removeOutput(item) }
        guard session.canAddInput(input) else { throw CaptureIssue.unavailable }
        session.addInput(input)
        color.alwaysDiscardsLateVideoFrames = true
        color.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        depth.alwaysDiscardsLateDepthData = true
        depth.isFilteringEnabled = false
        guard session.canAddOutput(color) else { throw CaptureIssue.format }
        session.addOutput(color)
        guard session.canAddOutput(depth) else { throw CaptureIssue.format }
        session.addOutput(depth)
        var best: (AVCaptureDevice.Format, AVCaptureDevice.Format)?
        var score = 0
        for format in camera.formats {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard size.width <= 1920, size.width * 3 == size.height * 4 else { continue }
            for metric in format.supportedDepthDataFormats {
                let desc = metric.formatDescription
                let d = CMVideoFormatDescriptionGetDimensions(desc)
                let type = CMFormatDescriptionGetMediaSubType(desc)
                guard type == kCVPixelFormatType_DepthFloat16 || type == kCVPixelFormatType_DepthFloat32,
                      d.width <= 640, d.width * size.height == d.height * size.width else { continue }
                let rank = Int(d.width)*10000 + Int(size.width)
                if rank > score { best = (format,metric); score = rank }
            }
        }
        guard let (videoFormat,depthFormat) = best else { throw CaptureIssue.format }
        try camera.lockForConfiguration()
        camera.activeFormat = videoFormat
        camera.activeDepthDataFormat = depthFormat
        camera.unlockForConfiguration()
        for connection in [color.connection(with: .video), depth.connection(with: .depthData)].compactMap({ $0 }) {
            connection.isEnabled = true
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }
        sync = AVCaptureDataOutputSynchronizer(dataOutputs: [depth, color])
        sync?.setDelegate(self, queue: queue)
    }

    func dataOutputSynchronizer(_ synchronizer: AVCaptureDataOutputSynchronizer,
                                didOutput synchronizedDataCollection: AVCaptureSynchronizedDataCollection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard enabled, now-last > 0.12,
              let z = synchronizedDataCollection.synchronizedData(for: depth) as? AVCaptureSynchronizedDepthData,
              let c = synchronizedDataCollection.synchronizedData(for: color) as? AVCaptureSynchronizedSampleBufferData,
              !z.depthDataWasDropped, !c.sampleBufferWasDropped,
              let rgb = CMSampleBufferGetImageBuffer(c.sampleBuffer) else { return }
        last = now
        autoreleasepool {
            guard let capture = encode(z.depthData, rgb) else { return }
            checkFrames()
            onFrame?(capture)
        }
    }

    private func encode(_ raw: AVDepthData, _ rgb: CVPixelBuffer) -> Capture? {
        let converted = raw.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        guard let cal = converted.cameraCalibrationData else { return nil }
        let map = converted.depthDataMap
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard w <= 640, h <= 640,
              CVPixelBufferGetWidth(rgb)*h == CVPixelBufferGetHeight(rgb)*w else { return nil }
        let ref = cal.intrinsicMatrixReferenceDimensions
        let sx = Float(w)/Float(ref.width), sy = Float(h)/Float(ref.height)
        let k = cal.intrinsicMatrix
        let x0 = k.columns.2.x*sx - 0.5, y0 = k.columns.2.y*sy - 0.5
        // Rotate both rasters and the camera axes together. On iPhone 16
        // the front sensor is landscape. Coordinates here are pixel centers.
        let calibration = [k.columns.1.y*sy, k.columns.0.x*sx,
                           rotated ? Float(h-1)-y0 : y0, rotated ? x0 : Float(w-1)-x0]
        guard calibration.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let image = CIImage(cvPixelBuffer: rgb).oriented(rotated ? .right : .left)
        let scale = min(1.0, 960.0 / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        let preview = UIImage(cgImage: cg)
        guard let jpeg = preview.jpegData(compressionQuality: 0.85),
              CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(map)
        var grid = [Float](repeating: 0, count: w*h)
        var middle = [Float]()
        for y in 0..<h {
            let row = base.advanced(by: y*stride).assumingMemoryBound(to: Float.self)
            for x in 0..<w {
                let d = row[x]
                guard d.isFinite, d > 0 else { continue }
                grid[rotated ? x*h+(h-1-y) : (w-1-x)*h+y] = d
                if abs(x-w/2)<w/20, abs(y-h/2)<h/20, d<2 { middle.append(d) }
            }
        }
        middle.sort()
        let cm = middle.isEmpty ? nil : Int((middle[middle.count/2]*100).rounded())
        var bytes = Data("FTD1".utf8)
        let header = [UInt32(h),UInt32(w),UInt32(jpeg.count)] + calibration.map { $0.bitPattern }
        header.withUnsafeBytes { bytes.append(contentsOf: $0) }
        grid.withUnsafeBytes { bytes.append(contentsOf: $0) }
        bytes.append(jpeg)
        return Capture(packet: bytes, image: preview, centimeters: cm)
    }
}
