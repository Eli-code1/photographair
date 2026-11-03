#if DEBUG
import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Settings > Diagnostics > "Vent suggestion test" (DEBUG builds only). Runs the suggestion service
/// on three built-in feature summaries and on generated test images, and shows the rules result,
/// the raw and sanitized model answer, and the time taken. This is how the feature is tried on a
/// real iPad without scanning a room.
struct VentSuggestionTestView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sampleAttempts: [Int: VentSuggestionAttempt] = [:]
    @State private var imageChoice = VentTestImage.grille
    @State private var imageAttempt: VentSuggestionAttempt?
    @State private var imageFeatures: VentFeatureSummary?
    @State private var isRunningImage = false
    @State private var isRunningSamples = false
    @State private var imageMessage: String?

    var body: some View {
        let service = environment.ventTypeSuggestions
        List {
            Section("Status") {
                LabeledContent("Apple Intelligence", value: service.availabilityDescription)
                    .accessibilityIdentifier("ventTest.availability")
                    .plainLine()
            }
            Section {
                Button("Run Samples Again") {
                    sampleAttempts = [:]
                    Task { await runSamples() }
                }
                .disabled(isRunningSamples)
                .accessibilityIdentifier("ventTest.rerunButton")
            }
            ForEach(Array(VentTypeSamples.builtIn.enumerated()), id: \.offset) { index, sample in
                Section(sample.title) {
                    // The rules result needs no model, so it is shown at once.
                    resultRows(
                        rules: RuleBasedVentTypeSuggester().suggestion(for: sample.features),
                        attempt: sampleAttempts[index],
                        id: "sample\(index)"
                    )
                    .plainLine()
                }
            }
            Section {
                // How the confirm sheet shows a suggestion, with the rules result of each sample.
                ForEach(Array(VentTypeSamples.builtIn.enumerated()), id: \.offset) { index, sample in
                    VentTypeSuggestionRow(
                        suggestion: sampleAttempts[index]?.final ?? RuleBasedVentTypeSuggester().suggestion(for: sample.features),
                        features: sample.features,
                        isLoading: false
                    )
                    .plainLine()
                }
                VentTypeSuggestionRow(suggestion: nil, features: nil, isLoading: false)
                    .plainLine()
            } header: {
                Text("Confirm sheet preview")
            }
            Section {
                Picker("Test image", selection: $imageChoice) {
                    ForEach(VentTestImage.allCases) { image in Text(image.title).tag(image) }
                }
                .accessibilityIdentifier("ventTest.imagePicker")
                Button("Run on Test Image") { Task { await runImage() } }
                    .disabled(isRunningImage)
                    .accessibilityIdentifier("ventTest.runImageButton")
            } header: {
                Text("Test image")
            } footer: {
                Text("Test images are drawn by the app and treated as a 0.60 by 0.60 m rectangle on the ceiling. Vision reads them on this iPad.")
            }
            Section {
                Group {
                    if let imageMessage {
                        Text(imageMessage).foregroundStyle(.secondary)
                    }
                    if let imageFeatures {
                        Text(imageFeatures.promptDescription).font(.caption.monospaced())
                    }
                    if let imageAttempt {
                        resultRows(rules: imageAttempt.rulesResult, attempt: imageAttempt, id: "image")
                    }
                }
                .plainLine()
            }
        }
        .accessibilityIdentifier("ventTest.list")
        .navigationTitle(VentSuggestionText.diagnosticsTitle)
        .task { await runSamples() }
    }

    @ViewBuilder
    private func resultRows(rules: VentTypeSuggestion, attempt: VentSuggestionAttempt?, id: String) -> some View {
        LabeledContent("Rules", value: Self.summary(rules))
            .accessibilityIdentifier("ventTest.rules.\(id)")
        if let attempt {
            LabeledContent("Raw model answer", value: attempt.rawModelAnswer ?? "None")
            LabeledContent("Sanitized", value: Self.summary(attempt.final))
                .accessibilityIdentifier("ventTest.final.\(id)")
            Text(attempt.final.reason).font(.caption)
            if let reason = attempt.fallbackReason {
                LabeledContent("Rules used because", value: reason)
            }
            LabeledContent("Time", value: String(format: "%.2f s", locale: Locale(identifier: "en_US_POSIX"), attempt.elapsedSeconds))
        } else if isRunningSamples || isRunningImage {
            HStack { ProgressView(); Text(VentSuggestionText.loading).foregroundStyle(.secondary) }
        } else {
            Text("Apple Intelligence was not asked. Vent type suggestions may be turned off in Settings.")
                .foregroundStyle(.secondary)
        }
    }

    private static func summary(_ suggestion: VentTypeSuggestion) -> String {
        "\(VentSuggestionText.typeTitle(suggestion.suggestedType)), \(suggestion.likelihood.rawValue), \(suggestion.confidence.rawValue), \(suggestion.source.rawValue)"
    }

    private func runSamples() async {
        guard !isRunningSamples else { return }
        isRunningSamples = true
        defer { isRunningSamples = false }
        for (index, sample) in VentTypeSamples.builtIn.enumerated() {
            // Nil when the feature is switched off; the rules rows above still show.
            guard let attempt = await environment.ventTypeSuggestions.diagnosticAttempt(for: sample.features) else { return }
            // The screen may have closed while the model was answering.
            guard !Task.isCancelled else { return }
            sampleAttempts[index] = attempt
        }
    }

    private func runImage() async {
        isRunningImage = true
        defer { isRunningImage = false }
        imageMessage = nil
        imageAttempt = nil
        let image = imageChoice
        guard let rendered = image.render() else {
            imageMessage = "The test image could not be drawn."
            return
        }
        let vision = await VentImageFeatureExtractor.features(fromJPEG: rendered.jpeg)
        let features = VentFeatureSummary(
            surfaceContext: .ceiling, widthMeters: 0.60, heightMeters: 0.60,
            heightAboveFloorMeters: 2.70, roomHeightMeters: 2.75,
            grilleScore: GrilleTextureAnalyzer.score(luminance: rendered.luminance, width: rendered.side, height: rendered.side),
            imageLabels: vision.labels, recognizedText: vision.recognizedText
        )
        imageFeatures = features
        imageAttempt = await environment.ventTypeSuggestions.diagnosticAttempt(for: features)
        if imageAttempt == nil { imageMessage = "Vent type suggestions are turned off in Settings." }
    }
}

/// Test images drawn in code, so no photo of a real room is needed or bundled.
enum VentTestImage: String, CaseIterable, Identifiable {
    case grille, window, exitSign

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grille: return "Striped grille"
        case .window: return "Window"
        case .exitSign: return "Exit sign"
        }
    }

    struct Rendered {
        var jpeg: Data
        var luminance: [UInt8]
        var side: Int
    }

    static let side = 256

    func render() -> Rendered? {
        let size = CGSize(width: Self.side, height: Self.side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            draw(in: context.cgContext, size: size)
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.85), let cgImage = image.cgImage,
              let luminance = Self.luminance(of: cgImage) else { return nil }
        return Rendered(jpeg: jpeg, luminance: luminance, side: Self.side)
    }

    private func draw(in context: CGContext, size: CGSize) {
        switch self {
        case .grille:
            context.setFillColor(UIColor(white: 0.85, alpha: 1).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(UIColor(white: 0.25, alpha: 1).cgColor)
            for row in stride(from: 16, to: Int(size.height) - 16, by: 16) {
                context.fill(CGRect(x: 16, y: CGFloat(row), width: size.width - 32, height: 7))
            }
        case .window:
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(UIColor(red: 0.45, green: 0.7, blue: 0.95, alpha: 1).cgColor)
            let pane = (size.width - 36) / 2
            for x in 0..<2 { for y in 0..<2 {
                context.fill(CGRect(x: 12 + CGFloat(x) * (pane + 12), y: 12 + CGFloat(y) * (pane + 12), width: pane, height: pane))
            } }
        case .exitSign:
            context.setFillColor(UIColor(red: 0.1, green: 0.5, blue: 0.2, alpha: 1).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            let text = NSAttributedString(string: "EXIT", attributes: [
                .font: UIFont.boldSystemFont(ofSize: 72), .foregroundColor: UIColor.white,
            ])
            UIGraphicsPushContext(context)
            text.draw(at: CGPoint(x: 40, y: 88))
            UIGraphicsPopContext()
        }
    }

    private static func luminance(of image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}
#endif
