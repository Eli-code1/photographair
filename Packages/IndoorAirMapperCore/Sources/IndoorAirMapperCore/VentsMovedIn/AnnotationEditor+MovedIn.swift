import Foundation

/// Task b85: every vent save goes through these, so a vent outside the room model is saved inside it and the
/// move is recorded, wherever it was saved from. Task 133: against the model in the scan's frame, where the vents are
/// (`CameraRoomModel`), so a camera vent on the real wall is never moved by the model's own offset.
extension AnnotationEditor {
    /// The vent as it is saved: moved into the room when it is outside the room model. A room with no scan, or
    /// a room model that can't be read, leaves it as it is. A vent found outside and left (fix round 1) comes
    /// back unchanged, with the facts for its record.
    func intoRoom(_ vent: HVACAnnotation) async -> (vent: HVACAnnotation, move: VentIntoRoomMove?) {
        guard let geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID),
              let move = VentIntoRoom.move(vent, geometry: geometry) else { return (vent, nil) }
        return (move.vent, move)
    }

    /// Task b111: the tilt a vent the scan found is saved with (`VentSurfaceSnap.measuredTiltDegrees`). Nil in a
    /// room with no scan, or a room model that can't be read.
    func measuredTilt(of vent: HVACAnnotation) async -> Int? {
        guard let geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID) else { return nil }
        return VentSurfaceSnap.measuredTiltDegrees(for: vent, geometry: geometry)
    }

    /// Bug hunt 6: the vent at the place Review in 3D draws it (`VentSurfaceSnap.pose`), its turn kept. As it is in
    /// a room with no scan, or when it lies on no surface of the room model.
    func onItsSurface(_ vent: HVACAnnotation) async -> HVACAnnotation {
        guard let geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID),
              let pose = VentSurfaceSnap.pose(for: vent, geometry: geometry) else { return vent }
        var matrix = vent.transform.simdMatrix
        matrix.columns.3 = SIMD4<Float>(pose.transform.position, 1)
        guard let transform = try? SpatialTransform(validating: matrix) else { return vent }
        var moved = vent
        moved.transform = transform
        return moved
    }

    /// Written only after the vent's own save succeeded, so a failed save leaves no record.
    func recordMoves(_ moves: [VentIntoRoomMove], source: VentMoveSource, now: Date) async {
        await VentMoveRecording.record(moves, source: source, store: store, projectID: projectID, roomID: roomID, now: now)
    }

    /// Once per opening of the room: vents saved outside before (a room saved before task b85, or one whose room
    /// model changed with a new scan) are moved in and saved. When that save fails the room opens as it was.
    func movingVentsIntoRoom(_ annotations: RoomAnnotations) async -> RoomAnnotations {
        guard !annotations.hvac.isEmpty,
              let geometry = try? await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID) else { return annotations }
        let found = VentIntoRoom.moves(annotations.hvac, geometry: geometry)
        guard !found.isEmpty else { return annotations }
        let now = Date()
        let moves = found.filter(\.isMoved)
        // Fix round 1: a vent left where it was saved (an open outline) is recorded once, and nothing is saved.
        guard !moves.isEmpty else {
            await recordMoves(found, source: .roomOpened, now: now)
            return annotations
        }
        var updated = annotations
        for move in moves {
            guard let index = updated.hvac.firstIndex(where: { $0.id == move.vent.id }) else { continue }
            var vent = move.vent
            vent.updatedAt = now
            updated.hvac[index] = vent
        }
        do {
            try await persist(updated)
        } catch {
            AppLog.hvac.error("Vents outside the room model could not be moved in: \(String(describing: error), privacy: .public)")
            return annotations
        }
        await recordMoves(found, source: .roomOpened, now: now)
        return updated
    }
}
