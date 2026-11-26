import CryptoKit
import ImageIO
import SwiftUI
import UIKit
import IndoorAirMapperCore

/// The owner, 2026-10-27: no picture with people in it goes to the lab; 2026-10-31: nor one with
/// someone's information. The room's pictures that nobody has looked at yet, in a grid; the checks
/// on the iPad have already marked the ones with people or readable text as "Stays on this iPad"
/// (the screen doesn't say why), and task 107 (the owner, 2026-11-25) marks every other picture to upload, also one
/// whose checks haven't finished. A tap changes a mark. A larger preview is available for each picture.
/// Done saves the marks for the whole grid.
struct PictureReviewView: View {
    let directory: URL
    /// Whether this iPad sends to the lab now, for what VoiceOver says about a tile.
    let sendingToLab: Bool
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @State private var pictures: [ReviewPicture] = []
    @State private var marks: [String: PictureDecision] = [:]
    @State private var preview: ReviewPicture?
    @State private var showSaveError = false
    @State private var isLooking = true
    @State private var hasListedPictures = false
    @State private var didReachCheckLimit = false
    /// Review should-fix 2: the 5 seconds are up, and the screen's own check has ended (`PictureReview.showsUnfinishedNotice`).
    @State private var timeIsUp = false
    @State private var checkEnded = false
    @State private var checking: Task<Void, Never>?
    /// Task 88 (bughunt-pictures-sync.md, item 1): the pictures the person tapped (a tile, or the preview's buttons). Done
    /// saves these as the person's own choice, and every other picture by its default mark (task 107).
    @State private var tapped: Set<String> = []
    /// Review E: tapped before their checks answered, so a hold that comes later shows on the grid before Done.
    @State private var tappedBeforeAnAnswer: Set<String> = []

    private var groups: [PictureReviewGroup] { PictureReview.groups(of: pictures) }
    /// What the screen shows: the same bytes are one tile, with one mark.
    private var tiles: [ReviewPicture] { PictureReview.tiles(of: pictures) }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(PictureReviewText.screenHint)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("pictureReview.hint")
                    Text(sendingToLab ? PictureReviewText.confirmUpload : PictureReviewText.confirmSharing)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if didReachCheckLimit {
                        Label(PictureReviewText.incompleteChecks(sendingToLab: sendingToLab), systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("pictureReview.incompleteChecks")
                    }
                    if isLooking || !hasListedPictures {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(isLooking ? PictureReviewText.looking : PictureReviewText.loadingPictures)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier(isLooking ? "pictureReview.looking" : "pictureReview.loading")
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(PictureReviewText.tally(stays: count(.stays), approved: count(.send), sendingToLab: sendingToLab))
                                .font(.subheadline.weight(.medium))
                                .accessibilityIdentifier("pictureReview.tally")
                            Spacer(minLength: 0)
                            // Task 102 (Eli, 2026-11-25): one small button, as in Photos. Selected is "stays on this iPad".
                            let all = PictureReview.allButton(tiles: tiles.map(\.sha256), marks: marks)
                            Button(PictureReviewText.allButtonTitle(all)) { setAll(by: all) }
                                .font(.subheadline)
                                .buttonStyle(.borderless)
                                .accessibilityHint(PictureReviewText.allButtonHint(all, sendingToLab: sendingToLab))
                                .accessibilityIdentifier("pictureReview.allButton")
                        }
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.kind.title)
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityIdentifier("pictureReview.group.\(group.id)")
                                LazyVGrid(columns: columns, spacing: 8) {
                                    ForEach(group.pictures) { picture in
                                        let stays = mark(for: picture) == .stays
                                        PictureReviewTile(
                                            picture: picture,
                                            stays: stays,
                                            label: PictureReviewText.tileLabel(stays: stays, sendingToLab: sendingToLab),
                                            toggle: { tap(picture.sha256, to: stays ? .send : .stays) },
                                            open: { preview = picture }
                                        )
                                    }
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
                        .disabled(isLooking || !hasListedPictures)
                        .accessibilityIdentifier("pictureReview.done")
                }
            }
            .task { await load() }
            // Task 88: the 5 seconds count from the listing, and the checks go on after them: their answers keep
            // coming into the grid, and what they haven't finished shows as marked to upload (task 107). Task 102 (Eli, build 97: "if it
            // doesn't load in 5 seconds then timeout and fail"): these are the only 5 seconds; nothing counts as not
            // checked before Review Pictures opens.
            .task(id: hasListedPictures) {
                guard hasListedPictures, isLooking else { return }
                do {
                    try await Task.sleep(for: PictureReviewText.automaticCheckLimit)
                } catch {
                    return
                }
                guard !Task.isCancelled, isLooking else { return }
                timeIsUp = true
                updateNotice(book: SyncPeopleBook.load(fromDirectory: directory))
                isLooking = false
            }
            // Task 88: answers the look ahead writes while the screen is open come into the grid.
            .task(id: environment.picturePrecheck.revision) {
                guard hasListedPictures else { return }
                takeNewAnswers()
            }
            .onDisappear { checking?.cancel() }
            .sheet(item: $preview) { picture in
                PictureReviewPreview(picture: picture, sendingToLab: sendingToLab) { decision in
                    tap(picture.sha256, to: decision)
                    preview = nil
                }
            }
            .alert(PictureReviewText.saveFailed, isPresented: $showSaveError) {
                Button(PictureReviewText.closePreview) {}
            }
        }
    }

    private func count(_ decision: PictureDecision) -> Int {
        tiles.filter { mark(for: $0) == decision }.count
    }

    private func mark(for picture: ReviewPicture) -> PictureDecision {
        // Task 107: a picture without an answer of the checks is marked to upload until a check flags it or the person
        // keeps it on this iPad.
        marks[picture.sha256] ?? PictureReview.markWithoutAnAnswer
    }

    private func load() async {
        guard !hasListedPictures else { return }
        // Task 102: a people model load that failed is tried again as someone opens Review Pictures.
        PersonDetectorModel.shared.tryAgain(at: .reviewPicturesOpened, cameraRuns: environment.arSessionManager.activeRoomID != nil)
        let directory = directory
        let hashes = environment.picturesWaiting.hashes
        let listing = Task.detached(priority: .userInitiated) {
            let found = PictureReview.waiting(inRoomDirectory: directory, hashes: hashes)
            let tiles = PictureReview.tiles(of: found)
            return (found, tiles, PictureReview.cachedMarks(for: tiles, directory: directory))
        }
        let (found, tiles, cached) = await withTaskCancellationHandler {
            await listing.value
        } onCancel: {
            listing.cancel()
        }
        guard !Task.isCancelled else { return }
        pictures = found
        marks = cached
        hasListedPictures = true
        // Task 88 (bughunt item 1): the screen's own check runs even when the 5 seconds passed during the listing (no
        // `guard isLooking` here any more). What no check could read this launch gets its mark with no second try.
        let couldNotCheck = environment.picturePrecheck.failed
        checking = Task { @MainActor in
            _ = await PictureReview.firstMarks(
                for: tiles, directory: directory, checker: peopleCheck, textChecker: textCheck, skipping: couldNotCheck
            ) { sha, decision in
                await MainActor.run {
                    // Task 88: after the 5 seconds too; a picture the person tapped keeps their mark, unless (review E)
                    // they tapped it before this answer and the answer holds it: then the grid shows the lock again.
                    if !tapped.contains(sha) { marks[sha] = decision } else { takeNewAnswers() }
                    return true
                }
            }
            guard !Task.isCancelled else { return }
            isLooking = false
            // Task 102: the screen's check ended, maybe before the 5 seconds with pictures still without an answer, so
            // they show as not checked here too. Review should-fix 2: and when it answered every one, the notice goes.
            checkEnded = true
            updateNotice(book: SyncPeopleBook.load(fromDirectory: directory))
        }
        await checking?.value
        checking = nil
    }

    private var peopleCheck: any SyncPeopleChecking {
        #if DEBUG
        if PictureReviewSeeder.isRequested { return PictureReviewSeeder.peopleCheck }
        #endif
        // Review must-fix 1: it waits for the model; the 5 seconds free the grid.
        return SyncRFDETRPeopleCheck(forReviewPictures: true)
    }

    private var textCheck: any SyncTextChecking {
        #if DEBUG
        if PictureReviewSeeder.isRequested { return PictureReviewSeeder.TextCheck() }
        #endif
        return SyncVisionTextCheck()
    }

    /// Task 88 (bughunt-pictures-sync.md, item 1): the newest answers of the checks, for the pictures nobody tapped, and
    /// (review E) a hold for a picture tapped before its answer.
    private func takeNewAnswers() {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        // Task 102: the notice goes once every picture nobody tapped has its answer (the same book, read once).
        apply(PictureReview.marksWithNewAnswers(grid, tiles: tiles, book: book), book: book)
    }

    /// Task 102, review should-fix 2: the notice over the grid follows the pictures nobody tapped whose checks have no
    /// answer yet, once the 5 seconds are up or the screen's own check ended.
    private func updateNotice(book: SyncPeopleBook) {
        let without = PictureReview.withoutAnAnswer(tiles: tiles.map(\.sha256), book: book).subtracting(tapped)
        didReachCheckLimit = PictureReview.showsUnfinishedNotice(timeIsUp: timeIsUp, checkEnded: checkEnded, withoutAnAnswer: without.count)
    }

    /// Task 102: Select All or Deselect All, the person's own tap on every picture of the grid.
    private func setAll(by button: PictureReview.AllButton) {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        var next = grid
        next.setAll(by: button, tiles: tiles.map(\.sha256), book: book)
        apply(next, book: book)
    }

    /// The person's tap on a tile or in the preview: it decides (review E: remembered as made before an answer when the
    /// picture has none yet).
    private func tap(_ sha: String, to decision: PictureDecision) {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        var next = grid
        next.tap(sha, to: decision, book: book)
        apply(next, book: book)
    }

    private var grid: PictureReview.GridMarks {
        var grid = PictureReview.GridMarks(marks: marks)
        grid.tapped = tapped
        grid.tappedBeforeAnAnswer = tappedBeforeAnAnswer
        return grid
    }

    /// Second review should-fix 1: the notice is worked out again with every change of the grid, the person's taps
    /// included, from the book the change already read, so after Deselect All it never says the pictures stay.
    private func apply(_ grid: PictureReview.GridMarks, book: SyncPeopleBook) {
        marks = grid.marks
        tapped = grid.tapped
        tappedBeforeAnAnswer = grid.tappedBeforeAnAnswer
        updateNotice(book: book)
    }

    /// Task 88 (bughunt-pictures-sync.md, item 1): Done records the person's own taps, and for every other picture its
    /// default mark from the newest book (task 107: to upload unless a check flagged it).
    private func finish() {
        let done = PictureReview.done(tiles: tiles.map(\.sha256), shown: Dictionary(uniqueKeysWithValues: tiles.map { ($0.sha256, mark(for: $0)) }),
                                      tapped: tapped, book: SyncPeopleBook.load(fromDirectory: directory))
        do {
            if let aside = try PictureReview.record(done, directory: directory) {
                // Task 94 (code audit SYNC-17): a book that couldn't be read is kept under another name.
                AppLog.record("sync", "an unreadable picture book was set aside as \(aside.lastPathComponent)")
            }
        } catch {
            AppLog.record("sync", "the picture marks could not be saved: \(error)")
            showSaveError = true
            return
        }
        AppLog.record("sync", PictureReview.doneLine(done))
        onDone()
        dismiss()
    }
}

/// Each tile has one control to change its mark and another to open a larger picture.
private struct PictureReviewTile: View {
    let picture: ReviewPicture
    let stays: Bool
    let label: String
    let toggle: () -> Void
    let open: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: toggle) {
            // The plain color sets the cell's size, so a picture of any shape can't change it.
            Color(.secondarySystemBackground)
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit().padding(4)
                    }
                }
                .clipped()
                .overlay(alignment: .topLeading) {
                    if stays {
                        Label(label, systemImage: "lock.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: Capsule())
                            .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(stays ? Color.accentColor : Color.clear, lineWidth: 3))
                .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(stays && image == nil)
        .accessibilityLabel(label)
        .accessibilityIdentifier("pictureReview.tile")
        .overlay(alignment: .bottomTrailing) {
            Button(action: open) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PictureReviewText.openPreview)
            .accessibilityIdentifier("pictureReview.preview")
            .padding(4)
        }
        .task(id: picture.sha256) {
            let picture = picture
            image = await Task.detached(priority: .userInitiated) { PictureReviewImage.load(picture, maxPixels: 400) }.value
        }
    }
}

private struct PictureReviewPreview: View {
    let picture: ReviewPicture
    let sendingToLab: Bool
    let decide: (PictureDecision) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .accessibilityLabel(PictureReviewText.previewTitle)
                } else if loading {
                    ProgressView()
                } else {
                    Text(PictureReviewText.previewFailed)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
            .safeAreaInset(edge: .bottom) {
                ViewThatFits {
                    HStack { decisionButtons }
                    VStack { decisionButtons }
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
            }
            .navigationTitle(PictureReviewText.previewTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(PictureReviewText.closePreview) { dismiss() }
                }
            }
        }
        .task(id: picture.sha256) {
            let picture = picture
            image = await Task.detached(priority: .userInitiated) { PictureReviewImage.load(picture, maxPixels: 2048, verifyHash: true) }.value
            loading = false
        }
    }

    @ViewBuilder
    private var decisionButtons: some View {
        Button(PictureReviewText.keepPicture) { decide(.stays) }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("pictureReview.keep")
        Button(sendingToLab ? PictureReviewText.approveUpload : PictureReviewText.approveShare) { decide(.send) }
            .buttonStyle(.borderedProminent)
            .disabled(image == nil)
            .accessibilityIdentifier("pictureReview.approve")
    }
}

private enum PictureReviewImage {
    static func load(_ picture: ReviewPicture, maxPixels: Int, verifyHash: Bool = false) -> UIImage? {
        let source: CGImageSource?
        if verifyHash {
            guard let data = try? Data(contentsOf: picture.url),
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == picture.sha256 else { return nil }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        } else {
            source = CGImageSourceCreateWithURL(picture.url as CFURL, nil)
        }
        guard let source,
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
              ] as CFDictionary) else { return nil }
        let orientation: UIImage.Orientation
        switch picture.turnDegrees {
        case 90: orientation = .right
        case 180: orientation = .down
        case 270: orientation = .left
        default: orientation = .up
        }
        return UIImage(cgImage: cg, scale: 1, orientation: orientation)
    }
}
