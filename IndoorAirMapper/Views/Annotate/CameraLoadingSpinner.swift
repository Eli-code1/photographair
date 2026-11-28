import IndoorAirMapperCore
import SwiftUI

/// Task 137: what the camera view tells the screen about its picture, for the spinner. The rule is
/// `CameraPictureLoading` in the package; this only keeps the time since the opening and says when
/// the spinner's answer changes.
@MainActor
@Observable
final class CameraPictureLoadingSign {
    private(set) var showsSpinner = false
    @ObservationIgnored private var loading = CameraPictureLoading()
    @ObservationIgnored private var openedAt: TimeInterval = ProcessInfo.processInfo.systemUptime

    var wantsReadings: Bool { loading.wantsReadings }

    /// The camera view was put on the screen: its picture is not known yet.
    func opened() {
        loading = CameraPictureLoading()
        openedAt = ProcessInfo.processInfo.systemUptime
        update()
    }

    /// The camera view left the screen.
    func closed() {
        loading = CameraPictureLoading()
        if showsSpinner { showsSpinner = false }
    }

    func readView(brightness: Double?) {
        loading.readView(brightness: brightness)
        update()
    }

    func readSeen(brightness: Double?, cameraIsLive: Bool) {
        loading.readSeen(brightness: brightness, cameraIsLive: cameraIsLive)
        update()
    }

    /// Called for every frame the own picture draws, so it does nothing once the picture shows.
    func ownPictureDrew() {
        guard !loading.pictureShows else { return }
        loading.ownPictureDrew()
        update()
    }

    /// Time passed: the first moment may be over.
    func update() {
        let seconds = ProcessInfo.processInfo.systemUptime - openedAt
        let shows = loading.showsSpinner(secondsSinceOpen: seconds)
        guard shows != showsSpinner else { return }
        showsSpinner = shows
        AppLog.record("annotate", "camera loading spinner \(shows ? "shown" : "gone") " + String(format: "%.1fs", seconds) + " after the opening")
    }

    #if DEBUG
    /// For the form harness, whose camera is a black stand-in: the screen opened a second ago and its picture is
    /// still black.
    func debugOpenedBlack() {
        loading = CameraPictureLoading()
        openedAt = ProcessInfo.processInfo.systemUptime - 1
        update()
    }
    #endif
}

/// Task 137: a small system spinner in the middle of the camera picture while it is still black. No text, no box;
/// it takes no taps, so every button stays as it is. It fades in and out.
struct CameraLoadingSpinner: View {
    let shows: Bool

    var body: some View {
        ZStack {
            if shows {
                ProgressView()
                    .tint(.white)
                    .accessibilityIdentifier("annotate.cameraLoading")
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.3), value: shows)
    }
}
