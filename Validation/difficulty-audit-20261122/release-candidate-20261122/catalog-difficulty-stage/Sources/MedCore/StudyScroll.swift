import AppKit

enum StudyScroll {
    static func accelerated(_ event: NSEvent) -> NSEvent {
        guard event.type == .scrollWheel,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
              let copy = event.cgEvent?.copy() else { return event }

        // Scale the original event so AppKit retains gesture phases, momentum and direction.
        let factor = event.hasPreciseScrollingDeltas ? 1.5 : 2.0
        let field: CGEventField = event.hasPreciseScrollingDeltas ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventDeltaAxis1
        copy.setIntegerValueField(field, value: Int64((event.scrollingDeltaY * factor).rounded()))
        return NSEvent(cgEvent: copy) ?? event
    }
}
