import CoreMotion
import Foundation
import Observation
import QuartzCore

struct IMUSample: Sendable {
    let timestamp: Double
    let accelX: Double
    let accelY: Double
    let accelZ: Double
    let gyroX: Double
    let gyroY: Double
    let gyroZ: Double
}

@Observable
final class MotionManager {
    var accelX: Double = 0
    var accelY: Double = 0
    var accelZ: Double = 0
    var gyroX: Double = 0
    var gyroY: Double = 0
    var gyroZ: Double = 0

    @ObservationIgnored private let motionManager = CMMotionManager()
    @ObservationIgnored private let motionQueue = OperationQueue()

    @ObservationIgnored private var isRecording = false
    @ObservationIgnored private var recordingStartTime: Double = 0
    @ObservationIgnored private var samples: [IMUSample] = []
    @ObservationIgnored private let samplesLock = NSLock()

    init() {
        motionQueue.name = "motion.queue"
        motionQueue.maxConcurrentOperationCount = 1
    }

    func startUpdates() {
        guard motionManager.isDeviceMotionAvailable else {
            print("Device motion not available")
            return
        }

        motionManager.deviceMotionUpdateInterval = 1.0 / 100.0

        motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
            guard let self, let motion else { return }

            let accel = motion.userAcceleration
            let gyro = motion.rotationRate

            DispatchQueue.main.async {
                self.accelX = accel.x
                self.accelY = accel.y
                self.accelZ = accel.z
                self.gyroX = gyro.x
                self.gyroY = gyro.y
                self.gyroZ = gyro.z
            }

            if self.isRecording {
                let timestamp = CACurrentMediaTime() - self.recordingStartTime
                let sample = IMUSample(
                    timestamp: timestamp,
                    accelX: accel.x, accelY: accel.y, accelZ: accel.z,
                    gyroX: gyro.x, gyroY: gyro.y, gyroZ: gyro.z
                )
                self.samplesLock.lock()
                self.samples.append(sample)
                self.samplesLock.unlock()
            }
        }
    }

    func stopUpdates() {
        motionManager.stopDeviceMotionUpdates()
    }

    func startRecording() {
        samplesLock.lock()
        samples = []
        samplesLock.unlock()
        recordingStartTime = CACurrentMediaTime()
        isRecording = true
    }

    func stopRecording() -> [IMUSample] {
        isRecording = false
        samplesLock.lock()
        let captured = samples
        samples = []
        samplesLock.unlock()
        return captured
    }

    func samplesToCSV(_ samples: [IMUSample]) -> String {
        var csv = "timestamp,accel_x,accel_y,accel_z,gyro_x,gyro_y,gyro_z\n"
        for s in samples {
            csv += String(format: "%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n",
                          s.timestamp, s.accelX, s.accelY, s.accelZ,
                          s.gyroX, s.gyroY, s.gyroZ)
        }
        return csv
    }
}
