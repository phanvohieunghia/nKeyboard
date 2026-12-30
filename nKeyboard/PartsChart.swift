//
//  PartsChart.swift
//  nKeyboard
//

import Charts
import SwiftUI

/// What a whole is made of (the RAM or the disk): a ring with the used amount in the middle, next
/// to the parts and their sizes.
struct PartsChart: View {
    let group: MetricGroup
    let reading: MetricReading

    private struct Part: Identifiable {
        let key: MetricKey
        let value: Double
        let color: Color
        var id: MetricKey { key }
    }

    private var parts: [Part] {
        let hues = [ChartColor.first, ChartColor.second, ChartColor.third, ChartColor.fourth]
        // What is left over stays gray.
        let colors = hues.prefix(group.partKeys.count - 1) + [Color.secondary.opacity(0.3)]
        return zip(group.partKeys, colors).compactMap {
            key, color in
            reading.values[key].map { Part(key: key, value: $0, color: color) }
        }
    }

    var body: some View {
        let parts = parts
        let total = parts.reduce(0) { $0 + $1.value }
        HStack(spacing: 28) {
            Chart(parts) { part in
                SectorMark(
                    angle: .value(part.key.name, part.value), innerRadius: .ratio(0.64),
                    angularInset: 1
                )
                .cornerRadius(3)
                .foregroundStyle(part.color)
            }
            .chartLegend(.hidden)
            .overlay {
                VStack(spacing: 0) {
                    Text(verbatim: reading.text(group.usedKey) ?? "–")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text("used").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 150, height: 150)
            // The list next to it says the same in words.
            .accessibilityHidden(true)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                ForEach(parts) { part in
                    GridRow {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(part.color)
                                .frame(width: 11, height: 11)
                            Text(verbatim: part.key.name)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: part.key.text(part.value))
                            .gridColumnAlignment(.trailing)
                        Text(verbatim: MetricUnit.percent.text(100 * part.value / max(total, 1)))
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                    }
                    .monospacedDigit()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
