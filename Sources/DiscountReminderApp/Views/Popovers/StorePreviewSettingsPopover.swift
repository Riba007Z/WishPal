import DiscountReminderCore
import SwiftUI

public struct StorePreviewSettingsPopover: View {
    @ObservedObject var viewModel: DashboardViewModel
    @Environment(\.accentPalette) private var accent
    @Environment(\.uiScale) private var uiScale

    public init(viewModel: DashboardViewModel) {
        self.viewModel = viewModel
    }

    private let aspectRatios: [String] = ["16:10", "16:9", "4:3", "Full"]
    private let zoomOptions: [Int] = [75, 85, 100, 115]
    private let idleOptions: [(label: String, minutes: Int)] = [
        ("1m", 1),
        ("2m", 2),
        ("5m", 5),
        ("Off", 0)
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Store Page Preview")
                    .scaledFont(size: 13.5, weight: .semibold)
                Spacer()
                Button {
                    viewModel.isStorePreviewSettingsOpen = false
                } label: {
                    Image(systemName: "xmark")
                        .scaledFont(size: 10.5, weight: .bold)
                        .foregroundStyle(Color.secondary)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }

            Divider().overlay(Color.primary.opacity(0.10))

            // Aspect Ratio
            VStack(alignment: .leading, spacing: 5) {
                Text("ASPECT RATIO")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(Color.secondary)
                HStack(spacing: 4) {
                    ForEach(aspectRatios, id: \.self) { ratio in
                        let isSelected = viewModel.settings.storePagePreviewAspectRatio == ratio
                        pillOptionButton(title: ratio, isSelected: isSelected) {
                            viewModel.setStorePagePreviewAspectRatio(ratio)
                        }
                    }
                }
            }

            // Page Zoom
            VStack(alignment: .leading, spacing: 5) {
                Text("PAGE ZOOM")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(Color.secondary)
                HStack(spacing: 4) {
                    ForEach(zoomOptions, id: \.self) { pct in
                        let isSelected = viewModel.settings.storePagePreviewZoomPercent == pct
                        pillOptionButton(title: "\(pct)%", isSelected: isSelected) {
                            viewModel.setStorePagePreviewZoomPercent(pct)
                        }
                    }
                }
            }

            // Auto-Unload When Idle
            VStack(alignment: .leading, spacing: 5) {
                Text("AUTO-UNLOAD WHEN IDLE")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(Color.secondary)
                HStack(spacing: 4) {
                    ForEach(idleOptions, id: \.minutes) { opt in
                        let isSelected = viewModel.settings.storePagePreviewIdleMinutes == opt.minutes
                        pillOptionButton(title: opt.label, isSelected: isSelected) {
                            viewModel.setStorePagePreviewIdleMinutes(opt.minutes)
                        }
                    }
                }
            }

            Toggle(
                isOn: Binding(
                    get: { viewModel.settings.storePagePreviewMuted },
                    set: { viewModel.setStorePagePreviewMuted($0) }
                )
            ) {
                Text("Mute preview audio")
                    .scaledFont(size: 12)
            }
            .toggleStyle(.switch)
            .controlSize(scaledControlSize(uiScale))

            Divider().overlay(Color.primary.opacity(0.08))

            VStack(spacing: 5) {
                Button {
                    viewModel.hideStorePagePreview()
                } label: {
                    Text("Hide Store Page Preview")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AppleGlassButtonStyle())

                Text("Re-enable anytime in Customize View")
                    .scaledFont(size: 10.5)
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(14)
        .glassPopover(cornerRadius: 16)
    }

    private func pillOptionButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .scaledFont(size: 11, weight: isSelected ? .semibold : .medium)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? accent.primary : Color.primary.opacity(0.07))
                        .allowsHitTesting(false)
                )
                .foregroundStyle(isSelected ? accent.buttonForeground : Color.primary)
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
