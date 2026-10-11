import XCTest

/// XCUITest has pinch and rotate but no public two-finger drag. This drives the same event
/// synthesis XCUITest uses internally (XCSynthesizedEventRecord and XCPointerEventPath in
/// XCUIAutomation), through the Objective-C runtime, so the app receives real multi-touch events.
enum MultiTouchSynthesizer {
    enum SynthesisError: Error { case unavailable(String), failed(Error?) }

    /// Fingers press at `starts` (screen points, portrait), all move by `offset` over `duration`, then lift.
    static func drag(fingersAt starts: [CGPoint], by offset: CGVector, duration: TimeInterval = 0.8) throws {
        try move(starts.map { ($0, CGPoint(x: $0.x + offset.dx, y: $0.y + offset.dy)) }, duration: duration)
    }

    /// Each finger presses at its `from`, moves in a straight line to its `to` over `duration`, then
    /// lifts: a pinch, a turn, or both at once (task 55).
    static func move(_ fingers: [(from: CGPoint, to: CGPoint)], duration: TimeInterval = 0.8) throws {
        guard let recordClass = NSClassFromString("XCSynthesizedEventRecord") as? NSObject.Type,
              let pathClass = NSClassFromString("XCPointerEventPath") as? NSObject.Type else {
            throw SynthesisError.unavailable("event synthesis classes")
        }

        typealias InitRecord = @convention(c) (AnyObject, Selector, NSString, Int) -> AnyObject
        typealias InitPath = @convention(c) (AnyObject, Selector, CGPoint, Double) -> AnyObject
        typealias MovePath = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias LiftPath = @convention(c) (AnyObject, Selector, Double) -> Void
        typealias AddPath = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        typealias Synthesize = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool

        let initRecordSelector = NSSelectorFromString("initWithName:interfaceOrientation:")
        let initPathSelector = NSSelectorFromString("initForTouchAtPoint:offset:")
        let moveSelector = NSSelectorFromString("moveToPoint:atOffset:")
        let liftSelector = NSSelectorFromString("liftUpAtOffset:")
        let addSelector = NSSelectorFromString("addPointerEventPath:")
        let synthesizeSelector = NSSelectorFromString("synthesizeWithError:")

        let recordAlloc = try allocate(recordClass)
        let initRecord = unsafeBitCast(recordAlloc.method(for: initRecordSelector), to: InitRecord.self)
        // 1 is UIInterfaceOrientation.portrait.
        let record = initRecord(recordAlloc, initRecordSelector, "multiTouchDrag" as NSString, 1)

        let steps = 12
        for (start, end) in fingers {
            let offset = CGVector(dx: end.x - start.x, dy: end.y - start.y)
            let pathAlloc = try allocate(pathClass)
            let initPath = unsafeBitCast(pathAlloc.method(for: initPathSelector), to: InitPath.self)
            let path = initPath(pathAlloc, initPathSelector, start, 0)
            guard let pathObject = path as? NSObject else { throw SynthesisError.unavailable("pointer path") }
            let move = unsafeBitCast(pathObject.method(for: moveSelector), to: MovePath.self)
            // A short hold first, so the touches land together before moving, like real fingers.
            for step in 1...steps {
                let fraction = CGFloat(step) / CGFloat(steps)
                let point = CGPoint(x: start.x + offset.dx * fraction, y: start.y + offset.dy * fraction)
                move(pathObject, moveSelector, point, 0.1 + duration * Double(fraction))
            }
            let lift = unsafeBitCast(pathObject.method(for: liftSelector), to: LiftPath.self)
            lift(pathObject, liftSelector, 0.15 + duration)
            guard let recordObject = record as? NSObject else { throw SynthesisError.unavailable("event record") }
            let add = unsafeBitCast(recordObject.method(for: addSelector), to: AddPath.self)
            add(recordObject, addSelector, pathObject)
        }

        guard let recordObject = record as? NSObject else { throw SynthesisError.unavailable("event record") }
        let synthesize = unsafeBitCast(recordObject.method(for: synthesizeSelector), to: Synthesize.self)
        var error: NSError?
        guard synthesize(recordObject, synthesizeSelector, &error) else { throw SynthesisError.failed(error) }
    }

    private static func allocate(_ type: NSObject.Type) throws -> NSObject {
        guard let allocated = type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject else {
            throw SynthesisError.unavailable("alloc")
        }
        return allocated
    }
}
