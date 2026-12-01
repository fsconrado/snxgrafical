import Foundation

struct BinaryResolutionResult: Equatable, Sendable {
    let snxctlPath: String?
    let snxRsPath: String?
    let checkedSnxctlPaths: [String]
}

final class BinaryResolver: @unchecked Sendable {
    private let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    func resolve(customSnxctlPath: String? = nil) -> BinaryResolutionResult {
        var candidates: [String] = []
        if let custom = customSnxctlPath?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            candidates.append(custom)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/snxctl",
            "/usr/local/bin/snxctl",
            "/Applications/snx-rs.app/Contents/MacOS/snxctl"
        ])

        let snxctl = candidates.first { fileManager.isExecutableFile(atPath: $0) }

        var snxRsCandidates: [String] = []
        if let snxctl {
            let sibling = URL(fileURLWithPath: snxctl).deletingLastPathComponent().appendingPathComponent("snx-rs").path
            snxRsCandidates.append(sibling)
        }
        snxRsCandidates.append(contentsOf: [
            "/opt/homebrew/bin/snx-rs",
            "/usr/local/bin/snx-rs",
            "/Applications/snx-rs.app/Contents/MacOS/snx-rs"
        ])

        let snxRs = snxRsCandidates.first { fileManager.isExecutableFile(atPath: $0) }

        return BinaryResolutionResult(
            snxctlPath: snxctl,
            snxRsPath: snxRs,
            checkedSnxctlPaths: candidates
        )
    }
}
