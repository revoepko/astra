import SwiftUI

struct MenuBarContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        // Keep the root view non-scrollable: MenuBarExtra(.window) did not open
        // reliably in the local macOS menu bar when wrapped in a ScrollView.
        VStack(alignment: .leading, spacing: 18) {
            heroSection
            Divider()
            observedPowerUsageSection
            Divider()
            sleepSection
            Divider()
            actionRow
        }
        .padding(18)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 368)
    }

    private var heroSection: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("현재 전력")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.currentPowerDisplay)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .foregroundStyle(model.currentPowerWatts == nil ? .secondary : .primary)
                        .minimumScaleFactor(0.8)

                    Text("W")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("추정치")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(model.currentPowerQualityStatusTitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(currentPowerQualityStatusColor)

                    if !model.currentPowerQualityAccessory.isEmpty && model.currentPowerQualityAccessory != "추정치" {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(model.currentPowerQualityAccessory)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 0)

            averageSelectorSection
        }
    }

    private var averageSelectorSection: some View {
        VStack(alignment: .trailing, spacing: 10) {
            Menu {
                ForEach(EnergyUsageMetric.allCases) { metric in
                    Button {
                        model.selectedEnergyUsageMetric = metric
                    } label: {
                        if metric == model.selectedEnergyUsageMetric {
                            Label(metric.title, systemImage: "checkmark")
                        } else {
                            Text(metric.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(model.selectedEnergyUsageMetricTitle)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(model.selectedEnergyUsageMetricValueDisplay)
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .foregroundStyle(usageValueColor)
                    .minimumScaleFactor(0.8)

                Text(model.selectedEnergyUsageMetricUnitDisplay)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 136, alignment: .trailing)
    }

    private var sleepSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("최근 슬립")

            if let details = model.recentSleepDetails {
                usageRow(label: details.title, value: details.duration)

                HStack {
                    Spacer()

                    Text(details.range)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let supplementalTitle = details.supplementalTitle,
                   let supplementalDuration = details.supplementalDuration {
                    usageRow(label: supplementalTitle, value: "\(supplementalDuration) 포함")
                }
            } else {
                Text(model.recentSleepSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var observedPowerUsageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("전기 사용 시간")

            usageRow(label: "오늘", value: model.todayObservedPowerUsageDisplay)
            usageRow(label: "이번주", value: model.weekObservedPowerUsageDisplay)
            usageRow(label: "이번달", value: model.monthObservedPowerUsageDisplay)

            Text(model.observedPowerUsageNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var usageValueColor: Color {
        switch model.selectedEnergyUsageMetric {
        case .todayUsage:
            return model.energyUsage.today == nil ? .secondary : .primary
        case .weekUsage:
            return model.energyUsage.week == nil ? .secondary : .primary
        case .monthUsage:
            return model.energyUsage.month == nil ? .secondary : .primary
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button("지금 새로고침") {
                model.manualRefresh()
            }
            .buttonStyle(.bordered)

            if model.isUpdateCheckingAvailable {
                Button("업데이트 확인") {
                    model.checkForUpdates()
                }
                .buttonStyle(.bordered)
            }

            Spacer()

            Button("종료") {
                model.quit()
            }
            .buttonStyle(.plain)
        }
    }

    private func usageRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            Spacer()

            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.secondary)
    }

    private var currentPowerQualityStatusColor: Color {
        switch model.currentPowerQualityStatus {
        case .normal:
            return .secondary
        case .warning:
            return .orange
        case .unavailable:
            return .red
        }
    }
}
