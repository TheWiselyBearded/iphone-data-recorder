import Foundation
import ZIPFoundation
import UIKit
import Observation

enum CaptureMode: String, CaseIterable {
    case raw
    case synchronized

    var label: String {
        switch self {
        case .raw: "Raw"
        case .synchronized: "Synchronized"
        }
    }
}

struct Recording: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let date: Date
    let frameCount: Int
    let imuSampleCount: Int
    let duration: TimeInterval
}

@Observable
final class RecordingManager {
    var captureMode: CaptureMode = .raw
    var isRecording = false
    var recordingDuration: TimeInterval = 0
    var recordings: [Recording] = []
    var isProcessing = false

    @ObservationIgnored let cameraManager = CameraManager()
    @ObservationIgnored let motionManager = MotionManager()

    @ObservationIgnored private var recordingStartTime: Date?
    @ObservationIgnored private var durationTimer: Timer?
    @ObservationIgnored private var tempDirectory: URL?
    @ObservationIgnored private var activeMode: CaptureMode = .raw

    @ObservationIgnored private var recordingsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Recordings")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        loadExistingRecordings()
        cameraManager.configure()
    }

    func startRecording() {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = dateFormatter.string(from: Date())
        let recordingName = "recording_\(timestamp)"

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(recordingName)
        let framesDir = tempDir.appendingPathComponent("frames")

        do {
            try FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)
        } catch {
            print("Failed to create temp directories: \(error)")
            return
        }

        tempDirectory = tempDir
        recordingStartTime = Date()
        recordingDuration = 0
        activeMode = captureMode

        cameraManager.startRecording(to: framesDir)
        motionManager.startRecording()

        isRecording = true

        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let start = recordingStartTime else { return }
            recordingDuration = Date().timeIntervalSince(start)
        }
    }

    func stopRecording() {
        durationTimer?.invalidate()
        durationTimer = nil

        let frameTimestamps = cameraManager.stopRecording()
        let imuSamples = motionManager.stopRecording()
        let duration = recordingDuration
        let startDate = recordingStartTime ?? Date()

        isRecording = false
        isProcessing = true

        guard let tempDir = tempDirectory else {
            isProcessing = false
            return
        }

        let recordingsDir = recordingsDirectory
        let motionMgr = motionManager
        let mode = activeMode

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            let csv = motionMgr.samplesToCSV(imuSamples)
            let csvURL = tempDir.appendingPathComponent("imu_data.csv")
            try? csv.write(to: csvURL, atomically: true, encoding: .utf8)

            var frameCsv = "frame_index,timestamp,filename\n"
            for ft in frameTimestamps {
                let filename = String(format: "frame_%06d.jpg", ft.index)
                frameCsv += "\(ft.index),\(String(format: "%.6f", ft.timestamp)),\(filename)\n"
            }
            let frameCsvURL = tempDir.appendingPathComponent("frame_timestamps.csv")
            try? frameCsv.write(to: frameCsvURL, atomically: true, encoding: .utf8)

            if mode == .synchronized {
                let syncCsv = Self.buildSynchronizedCSV(frameTimestamps: frameTimestamps, imuSamples: imuSamples)
                let syncURL = tempDir.appendingPathComponent("synchronized_data.csv")
                try? syncCsv.write(to: syncURL, atomically: true, encoding: .utf8)
            }

            let metadata: [String: Any] = [
                "capture_mode": mode.rawValue,
                "start_time": ISO8601DateFormatter().string(from: startDate),
                "duration_seconds": duration,
                "frame_count": frameTimestamps.count,
                "imu_sample_count": imuSamples.count,
                "imu_rate_hz": 100,
                "camera_fps": 30,
                "resolution": "1280x720"
            ]
            if let jsonData = try? JSONSerialization.data(withJSONObject: metadata, options: .prettyPrinted) {
                let metadataURL = tempDir.appendingPathComponent("metadata.json")
                try? jsonData.write(to: metadataURL)
            }

            let zipName = tempDir.lastPathComponent + ".zip"
            let zipURL = recordingsDir.appendingPathComponent(zipName)
            try? FileManager.default.removeItem(at: zipURL)

            do {
                try FileManager.default.zipItem(at: tempDir, to: zipURL)
            } catch {
                print("Failed to create zip: \(error)")
            }

            try? FileManager.default.removeItem(at: tempDir)

            let recording = Recording(
                url: zipURL,
                name: tempDir.lastPathComponent,
                date: startDate,
                frameCount: frameTimestamps.count,
                imuSampleCount: imuSamples.count,
                duration: duration
            )

            DispatchQueue.main.async {
                self.recordings.insert(recording, at: 0)
                self.isProcessing = false
            }
        }
    }

    func deleteRecording(_ recording: Recording) {
        try? FileManager.default.removeItem(at: recording.url)
        recordings.removeAll { $0.id == recording.id }
    }

    func shareRecording(_ recording: Recording) {
        let activityVC = UIActivityViewController(activityItems: [recording.url], applicationActivities: nil)

        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootVC = windowScene.windows.first?.rootViewController else { return }

        var topVC = rootVC
        while let presented = topVC.presentedViewController {
            topVC = presented
        }

        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = topVC.view
            popover.sourceRect = CGRect(x: topVC.view.bounds.midX, y: topVC.view.bounds.midY, width: 0, height: 0)
        }

        topVC.present(activityVC, animated: true)
    }

    private static func buildSynchronizedCSV(
        frameTimestamps: [(index: Int, timestamp: Double)],
        imuSamples: [IMUSample]
    ) -> String {
        var csv = "frame_index,timestamp,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z,filename\n"
        guard !imuSamples.isEmpty else { return csv }

        let sorted = imuSamples.sorted { $0.timestamp < $1.timestamp }

        for ft in frameTimestamps {
            let t = ft.timestamp
            let filename = String(format: "frame_%06d.jpg", ft.index)

            // Find bracketing IMU samples for linear interpolation
            var lo = 0
            var hi = sorted.count - 1

            // Binary search for the last sample with timestamp <= t
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if sorted[mid].timestamp <= t {
                    lo = mid
                } else {
                    hi = mid - 1
                }
            }

            let sample: IMUSample
            if lo < sorted.count - 1 {
                let a = sorted[lo]
                let b = sorted[lo + 1]
                let dt = b.timestamp - a.timestamp
                if dt > 0 {
                    let frac = (t - a.timestamp) / dt
                    let f = min(max(frac, 0), 1)
                    sample = IMUSample(
                        timestamp: t,
                        accelX: a.accelX + (b.accelX - a.accelX) * f,
                        accelY: a.accelY + (b.accelY - a.accelY) * f,
                        accelZ: a.accelZ + (b.accelZ - a.accelZ) * f,
                        gyroX: a.gyroX + (b.gyroX - a.gyroX) * f,
                        gyroY: a.gyroY + (b.gyroY - a.gyroY) * f,
                        gyroZ: a.gyroZ + (b.gyroZ - a.gyroZ) * f
                    )
                } else {
                    sample = a
                }
            } else {
                // Frame time is beyond last IMU sample — use nearest
                sample = sorted[lo]
            }

            csv += String(
                format: "%d,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%@\n",
                ft.index, t,
                sample.accelX, sample.accelY, sample.accelZ,
                sample.gyroX, sample.gyroY, sample.gyroZ,
                filename
            )
        }
        return csv
    }

    private func loadExistingRecordings() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: recordingsDirectory, includingPropertiesForKeys: [.creationDateKey]) else { return }

        recordings = files
            .filter { $0.pathExtension == "zip" }
            .compactMap { url -> Recording? in
                let name = url.deletingPathExtension().lastPathComponent
                let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                let date = attrs?[.creationDate] as? Date ?? Date()
                return Recording(url: url, name: name, date: date, frameCount: 0, imuSampleCount: 0, duration: 0)
            }
            .sorted { $0.date > $1.date }
    }
}
