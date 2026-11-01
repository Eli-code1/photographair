import ImageIO
import SwiftUI
import UIKit
import IndoorAirMapperCore

/// The owner, 2026-10-27: no picture with people in it goes to the lab; 2026-10-31: nor one with
/// someone's information. The room's pictures that nobody has looked at yet, in a grid; the checks
/// on the iPad have already marked the ones with people or readable text as "Stays on this iPad"
/// (the screen doesn't say why). A tap changes a mark. Done records the marks
/// (`PictureReview.record`); only pictures left as "can go" are ever sent.
struct PictureReviewView: View {
    let directory: URL
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pictures: [ReviewPicture] = []
    @State private var marks: [String: PictureDecision] = [:]
    @State private var isLooking = true

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(PictureReviewText.screenHint)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("pictureReview.hint")
                    if isLooking {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(PictureReviewText.looking).foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("pictureReview.looking")
                    } else {
                        Text(PictureReviewText.tally(stays: count(.stays), goes: count(.send)))
                            .font(.subheadline.weight(.medium))
                            .accessibilityIdentifier("pictureReview.tally")
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(pictures) { picture in
                                PictureReviewTile(picture: picture, stays: marks[picture.sha256] != .send) {
                                    marks[picture.sha256] = marks[picture.sha256] == .send ? .stays : .send
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(PictureReviewText.screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(PictureReviewText.laterButton) { dismiss() }
                        .accessibilityIdentifier("pictureReview.later")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PictureReviewText.doneButton) { finish() }
                        .disabled(isLooking)
                        .accessibilityIdentifier("pictureReview.done")
                }
            }
            .task { await load() }
        }
    }

    private func count(_ decision: PictureDecision) -> Int {
        pictures.filter { (marks[$0.sha256] ?? .stays) == decision }.count
    }

    private func load() async {
        let directory = directory
        let found = await Task.detached { PictureReview.waiting(inRoomDirectory: directory) }.value
        pictures = found
        marks = await PictureReview.firstMarks(for: found, directory: directory, checker: peopleCheck, textChecker: SyncVisionTextCheck())
        isLooking = false
    }

    private var peopleCheck: any SyncPeopleChecking {
        #if DEBUG
        if PictureReviewSeeder.isRequested { return PictureReviewSeeder.NoPeople() }
        #endif
        return SyncVisionPeopleCheck()
    }

    private func finish() {
        var decisions: [String: PictureDecision] = [:]
        for picture in pictures { decisions[picture.sha256] = marks[picture.sha256] ?? .stays }
        do {
            try PictureReview.record(decisions, directory: directory)
        } catch {
            AppLog.record("sync", "the picture marks could not be saved: \(error)")
        }
        onDone()
        dismiss()
    }
}

/// One picture: a small copy, turned upright, with "Stays on this iPad" over it when it stays.
private struct PictureReviewTile: View {
    let picture: ReviewPicture
    let stays: Bool
    let toggle: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: toggle) {
            ZStack(alignment: .topLeading) {
                Color(.secondarySystemBackground)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .rotationEffect(.degrees(Double(picture.turnDegrees)))
                        .scaleEffect(picture.turnDegrees % 180 == 0 ? 1 : 4.0 / 3.0)
                }
                if stays {
                    Label(PictureReviewText.staysBadge, systemImage: "lock.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.regularMaterial, in: Capsule())
                        .padding(6)
                }
            }
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(stays ? Color.accentColor : Color.clear, lineWidth: 3))
            .opacity(stays ? 0.75 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stays ? PictureReviewText.staysBadge : PictureReviewText.goesLabel)
        .accessibilityIdentifier("pictureReview.tile")
        .task(id: picture.sha256) {
            let url = picture.url
            image = await Task.detached(priority: .userInitiated) { Self.thumbnail(of: url) }.value
        }
    }

    private static func thumbnail(of url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 400,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
