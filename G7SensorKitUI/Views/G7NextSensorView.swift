//
//  G7NextSensorView.swift
//  G7SensorKitUI
//
//  Copyright © 2026 LoopKit Authors. All rights reserved.
//

import G7SensorKit
import LoopKitUI
import SwiftUI

/// Where the next sensor is on its way to taking over.
enum G7NextSensorProgress: Equatable {
    /// Not heard from yet, so its start and warmup are unknown.
    case waitingForFirstReading
    case warmingUp(until: Date, length: TimeInterval)
    /// Warmed up; its first reliable reading switches the session over.
    case takingOver
    case failed(at: Date)

    init(_ next: G7NextSensor, now: Date = Date()) {
        if let failedAt = next.failedAt {
            self = .failed(at: failedAt)
        } else if let warmupEnd = next.warmupEnd {
            if next.latestReading?.algorithmState.isInWarmup == true, warmupEnd > now {
                self = .warmingUp(until: warmupEnd, length: next.warmupLength)
            } else {
                self = .takingOver
            }
        } else {
            self = .waitingForFirstReading
        }
    }

    /// How far the warmup has got, for the progress bar.
    func warmupFraction(now: Date = Date()) -> Double? {
        guard case .warmingUp(let until, let length) = self else {
            return nil
        }
        return 1 - max(0, until.timeIntervalSince(now)) / length
    }

    private static let remainingFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 2
        return formatter
    }()

    /// The warmup left, as "18 min" or "1 hr 5 min", rounded up to the minute.
    static func remainingWarmup(until: Date, now: Date) -> String {
        let minutes = max(1, (until.timeIntervalSince(now) / 60).rounded(.up))
        return remainingFormatter.string(from: minutes * 60) ?? ""
    }
}

extension G7NextSensor {
    /// As the sensor reported it, or the G7's until it has.
    var warmupLength: TimeInterval {
        warmupDuration ?? G7Sensor.defaultWarmupDuration
    }

    var warmupEnd: Date? {
        activatedAt?.addingTimeInterval(warmupLength)
    }

    /// When the sensor sent its latest reading.
    var lastHeard: Date? {
        guard let activatedAt, let latestReading else {
            return nil
        }
        return activatedAt.addingTimeInterval(TimeInterval(latestReading.messageTimestamp))
    }

    var modelName: String {
        G7SensorModel(advertisedName: sensorID)?.displayName(sessionLength: nil) ?? sensorID
    }
}

/// The sensor paired to take over from the current one: what it is, how far its warmup has got,
/// and the way to drop it.
struct G7NextSensorView: View {
    @ObservedObject var viewModel: G7SettingsViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.guidanceColors) private var guidanceColors
    @Environment(\.glucoseTintColor) private var glucoseTintColor

    @State private var showingDiscardConfirmation = false

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private let lastHeardFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    var body: some View {
        List {
            if let next = viewModel.nextSensor {
                Section {
                    progressCard(next)
                }

                Section(header: Text(LocalizedString("Sensor", comment: "Section header for sensor details"))) {
                    G7SensorIdentityRows(
                        model: next.modelName,
                        name: next.sensorID,
                        serialNumber: nil,
                        pairingCode: next.pairingCode
                    )
                }

                Section(
                    header: Text(LocalizedString("Session", comment: "Section header for the next sensor's session dates")),
                    footer: Text(next.failedAt == nil
                        ? LocalizedString("The current sensor keeps giving readings. This sensor takes over at its first reading after warmup.", comment: "Footer of the next sensor page explaining when it takes over")
                        : LocalizedString("This sensor will not take over. The current sensor stays in use; discard this one and pair a new sensor.", comment: "Footer of the next sensor page after it failed"))
                ) {
                    LabeledValueView(
                        label: LocalizedString("Paired", comment: "Row label for when the sensor was paired"),
                        value: dateFormatter.string(from: next.pairedAt)
                    )
                    if let activatedAt = next.activatedAt {
                        LabeledValueView(
                            label: LocalizedString("Sensor Start", comment: "title for g7 settings row showing sensor start time"),
                            value: dateFormatter.string(from: activatedAt)
                        )
                    }
                    if next.failedAt == nil, let warmupEnd = next.warmupEnd {
                        LabeledValueView(
                            label: LocalizedString("Warmup Done", comment: "Row label for when the next sensor's warmup completes"),
                            value: dateFormatter.string(from: warmupEnd)
                        )
                    }
                    if let lastHeard = next.lastHeard {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            LabeledValueView(
                                label: LocalizedString("Last Heard", comment: "Row label for when the next sensor last sent a reading"),
                                value: lastHeardFormatter.localizedString(for: min(lastHeard, context.date), relativeTo: context.date)
                            )
                        }
                    }
                    if let failedAt = next.failedAt {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(guidanceColors.critical)
                            Text(LocalizedString("Sensor Failed", comment: "Row label for when the next sensor was first seen to have failed"))
                            Spacer()
                            Text(dateFormatter.string(from: failedAt))
                                .foregroundColor(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Section {
                    Button(role: .destructive, action: { showingDiscardConfirmation = true }) {
                        Text(LocalizedString("Discard Next Sensor", comment: "Button to drop the sensor paired to take over"))
                    }
                }
            }
        }
        .insetGroupedListStyle()
        .navigationBarTitle(Text(LocalizedString("Next Sensor", comment: "Navigation title of the next sensor page")), displayMode: .inline)
        .confirmationDialog(
            LocalizedString("Discard Next Sensor?", comment: "Title of the confirmation for dropping the next sensor"),
            isPresented: $showingDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button(LocalizedString("Discard", comment: "Confirmation button to drop the next sensor"), role: .destructive) {
                viewModel.discardNextSensor()
            }
            Button(LocalizedString("Cancel", comment: "Button text to cancel G7 setup"), role: .cancel) {}
        } message: {
            Text(LocalizedString("The current sensor stays in use. Pair the new sensor again to have it take over.", comment: "Message of the confirmation for dropping the next sensor"))
        }
        // Discarded, or it took over: there is no next sensor left to show.
        .onChange(of: viewModel.nextSensor == nil) { _, isGone in
            if isGone {
                dismiss()
            }
        }
    }

    /// The warmup as the settings screen shows the current sensor's: what is under way, the time left,
    /// and a bar.
    private func progressCard(_ next: G7NextSensor) -> some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let progress = G7NextSensorProgress(next, now: context.date)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(progressLabel(progress))
                        .foregroundColor(isFailed(progress) ? guidanceColors.critical : .secondary)
                    Spacer()
                    if case .warmingUp(let until, _) = progress {
                        Text(G7NextSensorProgress.remainingWarmup(until: until, now: context.date))
                            .font(.system(size: 28, weight: .bold))
                    }
                }
                .accessibilityElement(children: .combine)
                G7LifecycleBar(
                    progress: progressBarValue(progress, now: context.date),
                    color: isFailed(progress) ? guidanceColors.critical : glucoseTintColor
                )
            }
            .padding(.vertical, 4)
        }
    }

    private func progressLabel(_ progress: G7NextSensorProgress) -> String {
        switch progress {
        case .waitingForFirstReading:
            return LocalizedString("Waiting for first reading", comment: "Sensor card label after pairing, before the first reading")
        case .warmingUp:
            return LocalizedString("Warmup completes in", comment: "Sensor card label during warmup, followed by the remaining time")
        case .takingOver:
            return LocalizedString("Takes over at its next reading", comment: "Next sensor card label once its warmup is done")
        case .failed:
            return LocalizedString("Sensor failed", comment: "Sensor card label after a sensor failure")
        }
    }

    private func progressBarValue(_ progress: G7NextSensorProgress, now: Date) -> Double {
        switch progress {
        case .waitingForFirstReading:
            return 0
        case .warmingUp:
            return progress.warmupFraction(now: now) ?? 0
        case .takingOver, .failed:
            return 1
        }
    }

    private func isFailed(_ progress: G7NextSensorProgress) -> Bool {
        if case .failed = progress {
            return true
        }
        return false
    }
}
