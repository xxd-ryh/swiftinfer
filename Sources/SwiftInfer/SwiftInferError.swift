import Foundation

/// Errors with a message meant for a human, not a stack dump.
/// PRD requirement: explicit failure with a suggested smaller model,
/// never a silent crash.
public enum SwiftInferError: LocalizedError {
    case modelNotFound(String)
    case insufficientMemory(neededGB: Int, haveGB: Int, suggestion: String)
    case engineUnavailable(String)
    case invalidRequest(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotFound(let id):
            return """
            Model '\(id)' is not downloaded. Run:
                swiftinfer pull \(id)
            or browse 4-bit models at https://huggingface.co/mlx-community
            """
        case .insufficientMemory(let needed, let have, let suggestion):
            return """
            This model needs ~\(needed) GB of unified memory but this Mac has \(have) GB.
            \(suggestion)
            Apple Silicon shares memory between CPU and GPU - a model that does not
            fit cannot be swapped around, it simply fails.
            """
        case .engineUnavailable(let reason):
            return "Engine unavailable: \(reason)"
        case .invalidRequest(let reason):
            return "Invalid request: \(reason)"
        }
    }
}
