import CoreLocation
import Foundation
import IndoorAirMapperCore
import MapKit

/// Task 90 (the owner, 2026-11-24: "Use Apple's lookup", "if offline just show nothing for location"): asks Apple Maps
/// once for the street and town of a room's saved location and saves the name next to it (`RoomPlaceName`). It runs
/// after a scan saves its location and when a room's screen opens with a location but no name. Only the location goes
/// to Apple. It never blocks a screen, never retries on its own, never runs for a room without a location, and never
/// runs in a launch that takes no real location (`PlaceNameSwitch`).
///
/// Review of task 90: an answered lookup is remembered across launches (`PlaceNameAttempts`, room IDs and fix times
/// only, never the place), only a real offline error may ask again (`PlaceNameOffline`), an approximate location gets
/// its town only, nothing goes to Apple while the app may not use the location, and the name is the iPad's own
/// bookkeeping (`ProjectStoring.updateRoomBookkeeping`).
@MainActor
final class RoomPlaceNamer {
    static let shared = RoomPlaceNamer(arguments: ProcessInfo.processInfo.arguments)

    /// Where the answered lookups are kept between launches.
    static let answeredKey = "placeName.answeredLookups"

    private let mode: PlaceNameMode
    private let defaults: UserDefaults?
    private var attempts: PlaceNameAttempts
    /// The lookup running for one fix of a room (`PlaceNameAttempts.key`), so a second caller (the room screen after
    /// the scan's save) waits for it, and a newer scan's fix never waits on an older one.
    private var running: [String: Task<RoomLocation?, Never>] = [:]

    private init(arguments: [String]) {
        #if DEBUG
        mode = PlaceNameSwitch.mode(arguments: arguments, isDebugBuild: true)
        #else
        mode = PlaceNameSwitch.mode(arguments: arguments, isDebugBuild: false)
        #endif
        // A UI test's fixed name keeps nothing between launches.
        defaults = mode == .live ? .standard : nil
        attempts = PlaceNameAttempts(answeredKeys: defaults?.stringArray(forKey: Self.answeredKey) ?? [])
    }

    /// The room's location with its new name, or nil when nothing changed (no lookup due, no name, offline).
    func nameIfNeeded(store: any ProjectStoring, projectID: UUID, roomID: UUID, location: RoomLocation?) async -> RoomLocation? {
        guard let location, RoomPlaceName.needsLookup(location),
              RoomPlaceName.mayLookUp(mode: mode, permission: RoomLocationRecorder.shared.permission) else { return nil }
        let key = PlaceNameAttempts.key(roomID: roomID, location: location)
        if let task = running[key] { return await task.value }
        guard attempts.mayStart(roomID: roomID, location: location) else { return nil }
        let task = Task { [mode] () -> RoomLocation? in
            let (name, outcome) = await Self.lookUp(location, mode: mode)
            var saved: RoomLocation?
            if let name {
                do {
                    saved = try await RoomPlaceName.save(name, lookedUpFor: location, store: store, projectID: projectID, roomID: roomID)
                } catch {
                    AppLog.record("location", "place name not saved: \(error.localizedDescription)")
                }
            }
            // Only the outcome goes in the log, never the place.
            AppLog.record("location", "place name lookup: \(outcome)")
            self.attempts.finished(roomID: roomID, location: location, outcome: outcome)
            self.defaults?.set(self.attempts.answeredKeys, forKey: Self.answeredKey)
            self.running[key] = nil
            return saved
        }
        running[key] = task
        return await task.value
    }

    private static func lookUp(_ location: RoomLocation, mode: PlaceNameMode) async -> (String?, PlaceNameAttempts.Outcome) {
        switch mode {
        case .off:
            return (nil, .noName)
        case .fixed(let name):
            let parts = RoomPlaceName.parts(PlaceNameParts(town: name, shortAddress: name), for: location)
            return (RoomPlaceName.text(from: parts), .named)
        case .live:
            let place = CLLocation(latitude: location.latitude, longitude: location.longitude)
            do {
                let answer: PlaceNameParts?
                if #available(iOS 26, *) {
                    guard let request = MKReverseGeocodingRequest(location: place) else { return (nil, .noName) }
                    let item = try await request.mapItems.first
                    answer = item.map { PlaceNameParts(town: $0.addressRepresentations?.cityName, shortAddress: $0.address?.shortAddress) }
                } else {
                    let placemark = try await CLGeocoder().reverseGeocodeLocation(place).first
                    answer = placemark.map { PlaceNameParts(number: $0.subThoroughfare, street: $0.thoroughfare, town: $0.locality) }
                }
                guard let answer, let name = RoomPlaceName.text(from: RoomPlaceName.parts(answer, for: location)) else { return (nil, .noName) }
                return (name, .named)
            } catch {
                return (nil, PlaceNameOffline.isOffline(error) ? .offline : .noName)
            }
        }
    }
}
