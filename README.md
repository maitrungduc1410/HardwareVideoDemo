# HardwareVideoDemo

A macOS SwiftUI app that demonstrates how streaming services like **Netflix** prevent screen recording of video content. During playback the video is fully visible on screen, but any screenshot or screen recording shows a black rectangle in its place — while the rest of the UI remains captured normally.

![Demo — left: live app, right: what a screenshot captures](demo.png)

## How to run

1. Open `HardwareVideoDemo.xcodeproj` in Xcode 26+
2. Place an MP4 file named `demo.mp4` in `HardwareVideoDemo/`
3. Build & run (macOS 15.7+ target)

## Architecture

```
┌─────────────────────────────────────────────────────┐
│  ContentView (SwiftUI)                              │
│  ┌───────────────────────────────────────────────┐  │
│  │  Title + Slider + Play/Pause + Mute           │  │
│  └───────────────────────────────────────────────┘  │
│  ┌───────────────────────────────────────────────┐  │
│  │  SecureVideoView (NSViewRepresentable)        │  │
│  │  └─ AVSampleBufferDisplayLayer                │  │
│  │     preventsCapture = true ← blacks out video │  │
│  │                               in captures     │  │
│  └───────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────┘

         ┌──────────────────────────┐
         │   VideoPlayerManager     │
         └────────┬─────────────────┘
                  │
    ┌─────────────┼─────────────────────┐
    ▼             ▼                     ▼
AVAssetReader  AVSampleBuffer-       AVSampleBuffer-
(demuxes MP4)  DisplayLayer          AudioRenderer
    │          (video decode)        (audio decode)
    │             │                     │
    │        VideoToolbox           Audio Toolbox
    │        (HW decode,            (decodes AAC
    │         implicit)              internally)
    │             │                     │
    │             └──────────┬──────────┘
    │                        ▼
    │            AVSampleBufferRender-
    │            Synchronizer
    │            (shared timebase keeps
    │             audio & video in sync)
    │                        │
    └── compressed ──────────┘
        CMSampleBuffers
```

**Data flow:**

1. `AVAssetReader` reads the MP4 and outputs compressed `CMSampleBuffer`s (H.264/HEVC for video, AAC for audio) — using `nil` output settings so samples stay compressed.
2. `AVSampleBufferDisplayLayer` receives compressed video samples and decodes them on the GPU via VideoToolbox internally. Setting `preventsCapture = true` is the one-line API that makes captured frames appear black.
3. `AVSampleBufferAudioRenderer` receives compressed audio samples and decodes them via Audio Toolbox internally.
4. `AVSampleBufferRenderSynchronizer` owns a shared `CMTimebase` that coordinates presentation timing across both renderers, keeping audio and video in sync.

**Screen capture protection** is achieved by a single property:

```swift
displayLayer.preventsCapture = true
```

This is inspired by Netflix — the display layer marks its content as non-capturable at the compositor level. No overlay windows or private APIs needed.
