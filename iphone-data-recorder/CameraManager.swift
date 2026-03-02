import AVFoundation
import UIKit
import CoreMedia

final class CameraManager: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()

    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let frameQueue = DispatchQueue(label: "camera.frames")

    private var _isRecording = false
    private var framesDirectory: URL?
    private var frameIndex: Int = 0
    private var recordingStartTime: Double = 0
    private var frameTimestamps: [(index: Int, timestamp: Double)] = []

    override nonisolated init() {
        super.init()
    }

    nonisolated func configure() {
        sessionQueue.async { [self] in
            session.beginConfiguration()
            session.sessionPreset = .hd1280x720

            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera) else {
                session.commitConfiguration()
                return
            }

            if session.canAddInput(input) {
                session.addInput(input)
            }

            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: frameQueue)

            if session.canAddOutput(videoOutput) {
                session.addOutput(videoOutput)
            }

            if let connection = videoOutput.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
            }
            do {
                try camera.lockForConfiguration()
                camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                camera.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                camera.unlockForConfiguration()
            } catch {
                print("Could not configure frame rate: \(error)")
            }

            session.commitConfiguration()
        }
    }

    nonisolated func startSession() {
        sessionQueue.async { [self] in
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    nonisolated func stopSession() {
        sessionQueue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    nonisolated func startRecording(to directory: URL) {
        frameQueue.async { [self] in
            framesDirectory = directory
            frameIndex = 0
            recordingStartTime = CACurrentMediaTime()
            frameTimestamps = []
            _isRecording = true
        }
    }

    nonisolated func stopRecording() -> [(index: Int, timestamp: Double)] {
        var timestamps: [(index: Int, timestamp: Double)] = []
        frameQueue.sync { [self] in
            _isRecording = false
            timestamps = frameTimestamps
            frameTimestamps = []
        }
        return timestamps
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard _isRecording, let framesDirectory else { return }

        let timestamp = CACurrentMediaTime() - recordingStartTime

        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImage = CIImage(cvPixelBuffer: imageBuffer)
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }
        let uiImage = UIImage(cgImage: cgImage)
        guard let jpegData = uiImage.jpegData(compressionQuality: 0.8) else { return }

        let filename = String(format: "frame_%06d.jpg", frameIndex)
        let fileURL = framesDirectory.appendingPathComponent(filename)

        do {
            try jpegData.write(to: fileURL)
            frameTimestamps.append((index: frameIndex, timestamp: timestamp))
            frameIndex += 1
        } catch {
            print("Failed to write frame: \(error)")
        }
    }
}
