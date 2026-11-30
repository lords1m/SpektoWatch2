import Foundation

enum SpektoWatchError: LocalizedError, Equatable {
    case audioEngineFailure(reason: String)
    case microphonePermissionDenied
    case watchNotReachable
    case metalInitializationFailed
    case filterValidationFailed(reason: String)
    case invalidAudioFormat
    case recordingFailed(reason: String)
    case fileSystemError(reason: String)
    
    var errorDescription: String? {
        switch self {
        case .audioEngineFailure(let reason):
            return String(localized: "Audio engine error: \(reason)", comment: "Error message. The placeholder is the underlying failure reason.")
        case .microphonePermissionDenied:
            return String(localized: "Microphone permission denied. Please enable it in Settings.", comment: "Error message shown when microphone access was denied.")
        case .watchNotReachable:
            return String(localized: "Apple Watch is not reachable. Please check the connection.", comment: "Error message shown when the paired Apple Watch cannot be reached.")
        case .metalInitializationFailed:
            return String(localized: "Metal could not be initialized. GPU acceleration is not available.", comment: "Error message shown when Metal setup fails.")
        case .filterValidationFailed(let reason):
            return String(localized: "Invalid filter configuration: \(reason)", comment: "Error message. The placeholder is the validation failure reason.")
        case .invalidAudioFormat:
            return String(localized: "Invalid audio format detected.", comment: "Error message shown for an unsupported audio format.")
        case .recordingFailed(let reason):
            return String(localized: "Recording failed: \(reason)", comment: "Error message. The placeholder is the underlying failure reason.")
        case .fileSystemError(let reason):
            return String(localized: "File system error: \(reason)", comment: "Error message. The placeholder is the underlying failure reason.")
        }
    }
    
    var recoverySuggestion: String? {
        switch self {
        case .microphonePermissionDenied:
            return String(localized: "Open Settings > Privacy & Security > Microphone and allow SpektoWatch access.", comment: "Recovery suggestion for denied microphone permission.")
        case .watchNotReachable:
            return String(localized: "Make sure the Watch is in range and the app is open on it.", comment: "Recovery suggestion when the Watch is not reachable.")
        case .audioEngineFailure:
            return String(localized: "Try restarting the app or reconnecting the audio interface.", comment: "Recovery suggestion after an audio engine failure.")
        case .invalidAudioFormat:
            return String(localized: "Check the settings of your audio interface.", comment: "Recovery suggestion for an invalid audio format.")
        default:
            return nil
        }
    }
}
