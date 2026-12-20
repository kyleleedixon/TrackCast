import Foundation
import Observation

@MainActor
@Observable
final class TrackDetailModel {
    enum State {
        case loading
        case loaded(ForecastPayload, isSample: Bool)
        case failed(String)
    }

    let trackID: String
    var state: State = .loading
    var selectedDate: String?

    private let api = APIClient()

    init(trackID: String) {
        self.trackID = trackID
    }

    var payload: ForecastPayload? {
        if case .loaded(let payload, _) = state { return payload }
        return nil
    }

    var isSample: Bool {
        if case .loaded(_, let sample) = state { return sample }
        return false
    }

    var orderedEvenings: [Evening] {
        DayOrder.ordered(payload?.evenings ?? [])
    }

    var selectedEvening: Evening? {
        guard let payload else { return nil }
        return payload.evenings.first(where: { $0.date == selectedDate }) ?? payload.evenings.first
    }

    func load() async {
        if payload == nil { state = .loading }
        do {
            let result: ForecastPayload
            let sample: Bool
            if AppConfig.isBackendConfigured {
                result = try await api.fetchForecast(trackID: trackID)
                sample = false
            } else {
                result = try APIClient.loadSample()
                sample = true
            }
            state = .loaded(result, isSample: sample)
            // Keep the user's tab if it still exists; otherwise open on tonight.
            if selectedDate == nil || !result.evenings.contains(where: { $0.date == selectedDate }) {
                selectedDate = result.evenings.first(where: { $0.isTonight })?.date ?? result.evenings.first?.date
            }
        } catch {
            if payload == nil {
                state = .failed(error.localizedDescription)
            }
        }
    }
}

/// Day-tab order: Friday, Saturday and Sunday first (in date order), then the
/// other evenings in date order. Tonight is marked wherever it lands.
enum DayOrder {
    static let weekend: Set<String> = ["Fri", "Sat", "Sun"]

    static func ordered(_ evenings: [Evening]) -> [Evening] {
        let sorted = evenings.sorted { $0.date < $1.date }
        return sorted.filter { weekend.contains($0.weekday) } + sorted.filter { !weekend.contains($0.weekday) }
    }

    /// Index of the first non-weekend tab, used to draw a divider.
    static func weekendCount(_ evenings: [Evening]) -> Int {
        evenings.filter { weekend.contains($0.weekday) }.count
    }
}
