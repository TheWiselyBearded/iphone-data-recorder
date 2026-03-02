import SwiftUI

struct ContentView: View {
    @State private var recorder = RecordingManager()
    @State private var showRecordings = false

    var body: some View {
        ZStack {
            CameraPreviewView(session: recorder.cameraManager.session)
                .ignoresSafeArea()

            VStack {
                topOverlay
                Spacer()
                modePicker
                bottomControls
            }
        }
        .onAppear {
            recorder.cameraManager.startSession()
            recorder.motionManager.startUpdates()
        }
        .onDisappear {
            recorder.cameraManager.stopSession()
            recorder.motionManager.stopUpdates()
        }
        .sheet(isPresented: $showRecordings) {
            RecordingsListView(recorder: recorder)
        }
    }

    private var topOverlay: some View {
        VStack(spacing: 4) {
            if recorder.isRecording {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.red)
                        .frame(width: 10, height: 10)
                    Text("REC")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(.red)
                    Text(formatDuration(recorder.recordingDuration))
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.6), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Accelerometer")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                HStack(spacing: 8) {
                    imuValue("X", recorder.motionManager.accelX)
                    imuValue("Y", recorder.motionManager.accelY)
                    imuValue("Z", recorder.motionManager.accelZ)
                }

                Text("Gyroscope")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 2)
                HStack(spacing: 8) {
                    imuValue("X", recorder.motionManager.gyroX)
                    imuValue("Y", recorder.motionManager.gyroY)
                    imuValue("Z", recorder.motionManager.gyroZ)
                }
            }
            .padding(10)
            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(.top, 8)
    }

    private func imuValue(_ label: String, _ value: Double) -> some View {
        HStack(spacing: 2) {
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(.yellow)
            Text(String(format: "%+.3f", value))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 65, alignment: .trailing)
        }
    }

    private var modePicker: some View {
        Picker("Capture Mode", selection: $recorder.captureMode) {
            ForEach(CaptureMode.allCases, id: \.self) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 40)
        .padding(.bottom, 12)
        .disabled(recorder.isRecording)
        .opacity(recorder.isRecording ? 0.5 : 1)
    }

    private var bottomControls: some View {
        HStack {
            Button {
                showRecordings = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(.black.opacity(0.5), in: Circle())
            }

            Spacer()

            Button {
                if recorder.isRecording {
                    recorder.stopRecording()
                } else {
                    recorder.startRecording()
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(.white, lineWidth: 4)
                        .frame(width: 70, height: 70)

                    if recorder.isRecording {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.red)
                            .frame(width: 28, height: 28)
                    } else {
                        Circle()
                            .fill(.red)
                            .frame(width: 58, height: 58)
                    }
                }
            }
            .disabled(recorder.isProcessing)

            Spacer()

            if recorder.isProcessing {
                ProgressView()
                    .tint(.white)
                    .frame(width: 50, height: 50)
            } else {
                Color.clear
                    .frame(width: 50, height: 50)
            }
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 20)
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        let tenths = Int((duration.truncatingRemainder(dividingBy: 1)) * 10)
        return String(format: "%02d:%02d.%d", minutes, seconds, tenths)
    }
}

struct RecordingsListView: View {
    var recorder: RecordingManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if recorder.recordings.isEmpty {
                    ContentUnavailableView(
                        "No Recordings",
                        systemImage: "video.slash",
                        description: Text("Recorded sessions will appear here.")
                    )
                } else {
                    List {
                        ForEach(recorder.recordings) { recording in
                            recordingRow(recording)
                        }
                        .onDelete { indexSet in
                            for index in indexSet {
                                recorder.deleteRecording(recorder.recordings[index])
                            }
                        }
                    }
                }
            }
            .navigationTitle("Recordings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func recordingRow(_ recording: Recording) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(recording.name)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                HStack(spacing: 12) {
                    if recording.duration > 0 {
                        Label("\(Int(recording.duration))s", systemImage: "clock")
                    }
                    if recording.frameCount > 0 {
                        Label("\(recording.frameCount) frames", systemImage: "photo.stack")
                    }
                    if recording.imuSampleCount > 0 {
                        Label("\(recording.imuSampleCount) IMU", systemImage: "gyroscope")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                recorder.shareRecording(recording)
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 18))
            }
        }
        .padding(.vertical, 4)
    }
}
