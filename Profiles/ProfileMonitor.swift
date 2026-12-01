import Foundation

public struct ProfileCheck: Sendable {
    public let result: Result<ProfileMetadata, ProfileError>
    public let reminder: String?

    public init(result: Result<ProfileMetadata, ProfileError>, reminder: String?) {
        self.result = result
        self.reminder = reminder
    }
}
