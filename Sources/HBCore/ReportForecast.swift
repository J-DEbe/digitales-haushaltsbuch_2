import Foundation

/// Prognoseregeln für die Diagramme der Auswertungen.
///
/// Eine einzige, transparente Regel: **Der Durchschnitt der letzten bis zu drei
/// abgeschlossenen Perioden mit Daten** (Monate bzw. Jahre), kaufmännisch gerundet.
/// Keine Trend-Extrapolation – ein einzelnes Ausreißer-Jahr darf die Prognose nicht
/// stark verzerrn.
/// - Perioden ohne Daten (Betrag 0) zählen nicht mit: Ein Monat ohne Buchungen ist
///   keine Aussage über die Zukunft.
/// - Die noch laufende Periode (laufender Monat bzw. laufendes Jahr) zählt nie mit:
///   Ihr unvollständiger Stand würde die Prognose nach unten verzerren.
public enum ReportForecast {

    /// Prognosewerte für die noch verbleibenden Monate eines laufenden Jahres.
    ///
    /// `throughMonth` ist der laufende (noch unvollständige) Monat (1...12); die
    /// Grundlage des Durchschnitts sind nur die **abgeschlossenen** Monate davor, das
    /// Ergebnis enthält genau `12 - throughMonth` prognostizierte Monatswerte.
    /// Leer, wenn nichts übrig ist, kein abgeschlossener Monat mit Daten existiert
    /// oder der Monat bereits der Dezember ist.
    public static func remainingMonths(of report: YearlyReport, kind: Kind, throughMonth: Int) -> [Int] {
        guard (1...12).contains(throughMonth), throughMonth < 12 else { return [] }
        let months = (kind == .income ? report.incomeByMonth : report.expenseByMonth)
        // months[0..<throughMonth] enthält den laufenden Monat; der zählt nicht mit.
        let finished = months[0..<(throughMonth - 1)].filter { $0 > 0 }
        guard let value = average(ofLast: finished) else { return [] }
        return Array(repeating: value, count: 12 - throughMonth)
    }

    /// Prognose für das Jahr nach den übergebenen Jahresberichten (die Reihenfolge
    /// spielt keine Rolle; Perioden ohne Daten für die Art zählen nicht mit).
    /// `nil`, wenn für die Art in keinem Jahr Daten liegen.
    ///
    /// `currentYear` ist das laufende (noch unvollständige) Jahr: Es darf als
    /// Stützpunkt gezeichnet werden, geht aber **nicht** in die Durchschnitts-
    /// Grundlage ein. `nil` bedeutet „kein laufendes Jahr übergeben“ – dann zählt
    /// jedes Jahr mit.
    public static func nextYear(of reports: [YearlyReport], kind: Kind, currentYear: Int? = nil) -> Int? {
        let relevant = reports.filter { $0.year != currentYear }
        let totals = relevant.map { kind == .income ? $0.totals.income : $0.totals.expense }
        return average(ofLast: totals.filter { $0 > 0 })
    }

    /// Der Durchschnitt der letzten bis zu drei Werte, kaufmännisch gerundet
    /// (wie `ExchangeRate`/`Money.parse`). `nil`, wenn keine Werte übergeben wurden.
    static func average(ofLast values: [Int], maxPeriods: Int = 3) -> Int? {
        let tail = values.suffix(maxPeriods)
        guard !tail.isEmpty else { return nil }
        let sum = tail.reduce(0, +)
        return (2 * sum + tail.count) / (2 * tail.count)   // kaufmännisch runden
    }
}