import SwiftUI
import Charts
import HBCore

/// Eine Stützstelle für die Liniendiagramme der Auswertungen: `x` ist ein Monat (1...12)
/// oder ein Jahr, die Beträge sind Cent. `nil` bedeutet: Diese Art kommt im gewählten
/// Bereich (Tab) nicht vor und wird daher nicht gezeichnet.
struct FlowPoint: Identifiable, Hashable {
    let x: Int
    let income: Int?
    let expense: Int?
    var id: Int { x }
}

/// Liniendiagramm Einnahmen/Ausgaben über `x` (Monaten oder Jahren), mit optionaler
/// Prognose (gestrichelter Ast ab dem letzten Ist-Wert). Reiner Darstellungsbaustein:
/// nimmt nur Daten an, keine Tab- oder Ansicht-Logik – dafür später auch anderswo
/// (z. B. Übersicht) wiederverwendbar.
///
/// Darstellungsentscheidungen (beide wichtig, damit Swift Charts sauber zeichnet):
/// - Die X-Achse ist **kategorial** (Beschriftungen wie „Jan“ oder „2025“ als geplotete
///   Werte) mit expliziter, sortierter Domain:categories laufen immer gleichmäßig von
///   erster zu letzter Stelle über die volle Breite – keine Quantils-Skalen-Eigenheiten.
/// - Jede Linie hat eine **Serien-Identität** über `.foregroundStyle(by:)`; die Farben
///   kommen aus `.chartForegroundStyleScale`. Ohne Serien-Identität verbinden Swift
///   Charts Linien sonst quer zusammen und färben sie falsch.
struct FlowChart: View {
    let points: [FlowPoint]
    var forecast: [FlowPoint] = []
    /// Beschriftung der X-Achse, z. B. Monatsname oder Jahreszahl.
    let xLabel: (Int) -> String

    // Serien-Identitäten (Schlüssel für Farbe und Legende).
    private static let incomeLabel = "Einnahmen"
    private static let expenseLabel = "Ausgaben"
    private static let incomeForecastLabel = "Einnahmen · Prognose"
    private static let expenseForecastLabel = "Ausgaben · Prognose"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                lineMarks(values(of: \.income), label: Self.incomeLabel, dashed: false)
                lineMarks(values(of: \.expense), label: Self.expenseLabel, dashed: false)
                lineMarks(forecastSegment(of: \.income), label: Self.incomeForecastLabel, dashed: true)
                lineMarks(forecastSegment(of: \.expense), label: Self.expenseForecastLabel, dashed: true)
            }
            .chartXScale(domain: orderedLabels)
            .chartXAxis {
                AxisMarks(values: orderedLabels) { value in
                    AxisValueLabel {
                        if let v = value.as(String.self) { Text(v) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(Money.format(Int((v * 100).rounded()))) }
                    }
                }
            }
            .chartForegroundStyleScale(domain: Self.scaleDomain, range: Self.scaleRange)
            .chartLegend(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            legend
        }
    }

    // MARK: Serien und Farben

    private static var scaleDomain: [String] {
        [incomeLabel, expenseLabel, incomeForecastLabel, expenseForecastLabel]
    }

    private static var scaleRange: [Color] {
        [.green, .red, .green.opacity(0.55), .red.opacity(0.55)]
    }

    // MARK: Daten für die Linien

    /// Ein Punkt auf einer Linie: x-Wert und Betrag in Euro.
    private struct LinePoint: Identifiable, Hashable {
        var id: Int { x }
        let x: Int
        let euros: Double
    }

    /// X-Werte aufsteigend, eindeutig – Grundlage der kategorialen Achsen-Reihenfolge.
    private var orderedX: [Int] {
        Array(Set((points + forecast).map(\.x))).sorted()
    }

    private var orderedLabels: [String] { orderedX.map(xLabel) }

    /// Ist-Werte einer Art, aufsteigend nach x; überspringt Stützstellen ohne diese Art.
    private func values(of pick: KeyPath<FlowPoint, Int?>) -> [LinePoint] {
        points.sorted { $0.x < $1.x }.compactMap { point in
            point[keyPath: pick].map { LinePoint(x: point.x, euros: Double($0) / 100) }
        }
    }

    /// Prognose-Werte einer Art; die Linie hängt am letzten Ist-Wert (der wird
    /// vorangestellt). Ohne Prognose für diese Art gibt es keine Serie – kein
    /// verwaister Einzel-Punkt am letzten Ist-Wert.
    private func forecastSegment(of pick: KeyPath<FlowPoint, Int?>) -> [LinePoint] {
        let segment = forecast.sorted { $0.x < $1.x }.compactMap { point in
            point[keyPath: pick].map { LinePoint(x: point.x, euros: Double($0) / 100) }
        }
        guard !segment.isEmpty, let anchor = values(of: pick).last else { return segment }
        return [anchor] + segment
    }

    @ChartContentBuilder
    private func lineMarks(_ values: [LinePoint], label: String, dashed: Bool) -> some ChartContent {
        if !values.isEmpty {
            ForEach(values) { value in
                LineMark(x: .value("X", xLabel(value.x)), y: .value("Betrag", value.euros))
                    .foregroundStyle(by: .value("Art", label))
                    .lineStyle(dashed ? StrokeStyle(lineWidth: 2, dash: [5, 4]) : StrokeStyle(lineWidth: 2))
            }
        }
    }

    // MARK: Legende

    private var legend: some View {
        HStack(spacing: 14) {
            if points.contains(where: { $0.income != nil }) {
                legendItem(Self.incomeLabel, color: .green)
                if forecast.contains(where: { $0.income != nil }) {
                    legendItem(Self.incomeForecastLabel, color: .green.opacity(0.55))
                }
            }
            if points.contains(where: { $0.expense != nil }) {
                legendItem(Self.expenseLabel, color: .red)
                if forecast.contains(where: { $0.expense != nil }) {
                    legendItem(Self.expenseForecastLabel, color: .red.opacity(0.55))
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func legendItem(_ text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 16, height: 3)
            Text(text)
        }
    }
}