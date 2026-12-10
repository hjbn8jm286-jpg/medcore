import CSQLite

// Only the owning Store actor accesses this handle; deinit runs after the actor releases it.
final class SQLiteConnection: @unchecked Sendable {
    let handle: OpaquePointer?
    init(_ handle: OpaquePointer?) { self.handle = handle }
    deinit { sqlite3_close_v2(handle) }
}

public enum StoreError: Error, Sendable {
    case invalidInput
}
