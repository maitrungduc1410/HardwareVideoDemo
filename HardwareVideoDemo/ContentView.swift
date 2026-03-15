import SwiftUI

/// Main UI: title, capture-protected video area, seek slider, and playback controls.
struct ContentView: View {
    @StateObject private var player = VideoPlayerManager()
    @State private var isSeeking = false
    @State private var seekValue: Double = 0

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 4) {
                Text("Hardware Video Demo")
                    .font(.title)
                    .fontWeight(.bold)
                Text("Screen-Recording Protected Player")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            // The display layer inside this view has preventsCapture = true,
            // so this area appears black in screenshots / screen recordings.
            SecureVideoView(displayLayer: player.displayLayer)
                .frame(maxWidth: .infinity)
                .frame(height: 400)
                .background(Color.black)

            // Seek slider with elapsed / total time labels.
            // While the user drags, `isSeeking` is true and the slider
            // tracks `seekValue` instead of the live playback position.
            // The actual seek happens only when the drag ends.
            HStack(spacing: 8) {
                Text(formatTime(isSeeking ? seekValue : player.currentTime))
                    .font(.caption)
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { isSeeking ? seekValue : player.currentTime },
                        set: { newValue in
                            seekValue = newValue
                            if !isSeeking { isSeeking = true }
                        }
                    ),
                    in: 0...max(player.duration, 0.01)
                ) { editing in
                    if editing {
                        isSeeking = true
                        seekValue = player.currentTime
                    } else {
                        player.seek(to: seekValue)
                        isSeeking = false
                    }
                }

                Text(formatTime(player.duration))
                    .font(.caption)
                    .monospacedDigit()
                    .frame(width: 48, alignment: .leading)
            }

            HStack(spacing: 16) {
                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.space, modifiers: [])

                Button {
                    player.toggleMute()
                } label: {
                    Image(systemName: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut("m", modifiers: [])
            }
        }
        .padding(24)
        .frame(minWidth: 640, minHeight: 540)
        .task {
            await player.load()
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
