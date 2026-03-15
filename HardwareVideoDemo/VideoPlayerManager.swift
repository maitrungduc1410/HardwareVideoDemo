import AVFoundation
import Combine

/// Manages video playback using a hardware-accelerated decoding pipeline:
///
/// 1. **AVAssetReader** demuxes the MP4 container, producing compressed
///    CMSampleBuffers for the video and audio tracks.
/// 2. **AVSampleBufferDisplayLayer** receives compressed video samples and
///    decodes them via VideoToolbox on the GPU. Setting `preventsCapture = true`
///    makes the rendered frames appear black in screenshots and screen recordings
///    while remaining fully visible on the physical display.
/// 3. **AVSampleBufferAudioRenderer** receives compressed audio samples and
///    decodes/plays them through Core Audio.
/// 4. **AVSampleBufferRenderSynchronizer** owns a shared CMTimebase that
///    coordinates presentation timing across both renderers, keeping audio
///    and video in sync.
final class VideoPlayerManager: ObservableObject {
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isMuted = false

    /// The display layer is public so the view layer can host it.
    let displayLayer = AVSampleBufferDisplayLayer()
    private let audioRenderer = AVSampleBufferAudioRenderer()
    private let synchronizer = AVSampleBufferRenderSynchronizer()

    private let asset: AVAsset
    private var videoTrack: AVAssetTrack?
    private var audioTrack: AVAssetTrack?
    private var reader: AVAssetReader?
    private var videoOutput: AVAssetReaderTrackOutput?
    private var audioOutput: AVAssetReaderTrackOutput?
    private var timeUpdateTimer: Timer?

    init() {
        guard let url = Bundle.main.url(forResource: "demo", withExtension: "mp4") else {
            fatalError("demo.mp4 not found in bundle")
        }
        asset = AVURLAsset(url: url)

        displayLayer.videoGravity = .resizeAspect
        // Screen-capture protection: the layer's content appears black in any
        // screenshot, screen recording, or screen-sharing session.
        displayLayer.preventsCapture = true
        // The synchronizer manages a shared timebase so video and audio stay in sync.
        synchronizer.addRenderer(displayLayer)
        synchronizer.addRenderer(audioRenderer)
    }

    /// Asynchronously loads track metadata and shows the first video frame.
    func load() async {
        do {
            let dur = try await asset.load(.duration)
            let tracks = try await asset.load(.tracks)
            self.duration = dur.seconds
            self.videoTrack = tracks.first { $0.mediaType == .video }
            self.audioTrack = tracks.first { $0.mediaType == .audio }

            prepareReader(from: .zero)
            feedVideoSamples(limit: 1)
        } catch {
            print("Failed to load asset: \(error)")
        }
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func toggleMute() {
        isMuted.toggle()
        audioRenderer.isMuted = isMuted
    }

    func play() {
        guard !isPlaying, videoTrack != nil else { return }

        // Restart from beginning if playback reached the end.
        if currentTime >= duration - 0.1 {
            currentTime = 0
            displayLayer.sampleBufferRenderer.flush()
            audioRenderer.flush()
            prepareReader(from: .zero)
        }

        isPlaying = true

        if reader?.status != .reading {
            prepareReader(from: CMTime(seconds: currentTime, preferredTimescale: 600))
        }

        // Setting rate to 1.0 starts the shared timebase, which drives
        // presentation timing for both video and audio renderers.
        synchronizer.setRate(1.0, time: CMTime(seconds: currentTime, preferredTimescale: 600))

        startFeeding()
        startTimeUpdates()
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false

        // Snapshot the current playback position before stopping the timebase.
        currentTime = synchronizer.currentTime().seconds
        synchronizer.setRate(0, time: synchronizer.currentTime())

        displayLayer.sampleBufferRenderer.stopRequestingMediaData()
        audioRenderer.stopRequestingMediaData()
        stopTimeUpdates()
    }

    func seek(to time: Double) {
        let t = max(0, min(time, duration))

        // Tear down the current pipeline: stop feeding, cancel the reader,
        // and flush any buffered samples from both renderers.
        displayLayer.sampleBufferRenderer.stopRequestingMediaData()
        audioRenderer.stopRequestingMediaData()
        reader?.cancelReading()
        displayLayer.sampleBufferRenderer.flush()
        audioRenderer.flush()

        let cmTime = CMTime(seconds: t, preferredTimescale: 600)
        prepareReader(from: cmTime)

        // The reader seeks to the nearest preceding keyframe, so the first
        // sample's PTS may differ from the requested time. We sync the
        // timebase to the actual PTS to avoid a presentation delay.
        if let firstSample = videoOutput?.copyNextSampleBuffer() {
            let actualPTS = CMSampleBufferGetPresentationTimeStamp(firstSample)
            synchronizer.setRate(0, time: actualPTS)
            currentTime = actualPTS.seconds
            displayLayer.sampleBufferRenderer.enqueue(firstSample)
        } else {
            synchronizer.setRate(0, time: cmTime)
            currentTime = t
        }

        if isPlaying {
            synchronizer.setRate(1.0, time: synchronizer.currentTime())
            startFeeding()
        }
    }

    // MARK: - Private

    /// Creates a new AVAssetReader starting at `time`, with outputs for
    /// both the video and audio tracks. Using nil outputSettings means
    /// samples stay compressed — the display layer and audio renderer
    /// each handle decompression internally (VideoToolbox for video,
    /// Audio Toolbox for audio).
    private func prepareReader(from time: CMTime) {
        reader?.cancelReading()

        do {
            let r = try AVAssetReader(asset: asset)
            r.timeRange = CMTimeRange(start: time, end: .positiveInfinity)

            if let vTrack = videoTrack {
                let vOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: nil)
                if r.canAdd(vOut) {
                    r.add(vOut)
                    videoOutput = vOut
                }
            }

            if let aTrack = audioTrack {
                let aOut = AVAssetReaderTrackOutput(track: aTrack, outputSettings: nil)
                if r.canAdd(aOut) {
                    r.add(aOut)
                    audioOutput = aOut
                }
            }

            r.startReading()
            reader = r
        } catch {
            print("Failed to create reader: \(error)")
        }
    }

    /// Registers pull-based callbacks: each renderer asks for data when its
    /// internal buffer has room, and we respond by copying the next batch
    /// of compressed samples from the reader outputs.
    private func startFeeding() {
        displayLayer.sampleBufferRenderer.requestMediaDataWhenReady(on: .main) { [weak self] in
            self?.feedVideoSamples(limit: 8)
        }
        audioRenderer.requestMediaDataWhenReady(on: .main) { [weak self] in
            self?.feedAudioSamples(limit: 8)
        }
    }

    private func feedVideoSamples(limit: Int) {
        guard let videoOutput, reader?.status == .reading else { return }

        var count = 0
        while displayLayer.sampleBufferRenderer.isReadyForMoreMediaData && count < limit {
            if let sample = videoOutput.copyNextSampleBuffer() {
                displayLayer.sampleBufferRenderer.enqueue(sample)
                count += 1
            } else {
                handlePlaybackEnded()
                break
            }
        }
    }

    private func feedAudioSamples(limit: Int) {
        guard let audioOutput, reader?.status == .reading else { return }

        var count = 0
        while audioRenderer.isReadyForMoreMediaData && count < limit {
            if let sample = audioOutput.copyNextSampleBuffer() {
                audioRenderer.enqueue(sample)
                count += 1
            } else {
                break
            }
        }
    }

    private func handlePlaybackEnded() {
        guard isPlaying else { return }
        isPlaying = false
        currentTime = duration
        synchronizer.setRate(0, time: CMTime(seconds: duration, preferredTimescale: 600))
        displayLayer.sampleBufferRenderer.stopRequestingMediaData()
        audioRenderer.stopRequestingMediaData()
        stopTimeUpdates()
    }

    /// Polls the synchronizer's timebase at 20 Hz to drive the seek slider.
    private func startTimeUpdates() {
        timeUpdateTimer?.invalidate()
        timeUpdateTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self, self.isPlaying else { return }
            let t = self.synchronizer.currentTime().seconds
            if t <= self.duration {
                self.currentTime = t
            }
        }
    }

    private func stopTimeUpdates() {
        timeUpdateTimer?.invalidate()
        timeUpdateTimer = nil
    }
}
