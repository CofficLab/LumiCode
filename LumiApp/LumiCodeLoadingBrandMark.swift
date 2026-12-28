import SwiftUI

struct LumiCodeLoadingBrandMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.25, green: 0.48, blue: 0.98), Color(red: 0.16, green: 0.28, blue: 0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                )
                .shadow(color: Color.blue.opacity(0.3), radius: 14, y: 6)

            Text("</>")
                .font(.system(size: 38, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
        }
        .frame(width: 96, height: 96)
        .accessibilityHidden(true)
    }
}
