import ModelBarCore
import SwiftUI

enum Presentation {
    static func bytes(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    // macOS hardware specifications report the 64 GiB configuration as 64 GB.
    static func gigabytes(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        return (Double(bytes) / 1_073_741_824).formatted(.number.precision(.fractionLength(1)))
    }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    static func pressureColor(_ pressure: Pressure) -> Color {
        switch pressure {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        case .unknown: .secondary
        }
    }

    static let accent = Color(red: 0.43, green: 0.49, blue: 0.40)
}

struct Surface: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme == .dark ? Color.white.opacity(0.055) : Color(red: 0.97, green: 0.955, blue: 0.927),
                        in: RoundedRectangle(cornerRadius: 10))
    }
}

extension View {
    func surface() -> some View { modifier(Surface()) }
}
