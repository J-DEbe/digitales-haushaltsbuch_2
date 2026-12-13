import SwiftUI

/// Die Liste der Bereiche. Neuer Bereich = neuer Ordner in Features/ + ein `case` hier.
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case dashboard, bookings, categories, budgets, reports

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "Übersicht"
        case .bookings: return "Buchungen"
        case .categories: return "Kategorien"
        case .budgets: return "Budgets"
        case .reports: return "Auswertungen"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.33percent"
        case .bookings: return "list.bullet.rectangle"
        case .categories: return "tag"
        case .budgets: return "chart.bar.xaxis"
        case .reports: return "tablecells"
        }
    }

    @ViewBuilder var view: some View {
        switch self {
        case .dashboard: DashboardView()
        case .bookings: BookingsView()
        case .categories: CategoriesView()
        case .budgets: BudgetsView()
        case .reports: ReportsView()
        }
    }
}

struct ContentView: View {
    @State private var selection: AppSection? = .dashboard

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.icon).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 190, max: 240)
        } detail: {
            (selection ?? .dashboard).view
        }
    }
}
