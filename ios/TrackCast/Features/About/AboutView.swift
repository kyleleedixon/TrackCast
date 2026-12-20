import SwiftUI

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("How TrackCast works")
                    .font(.system(size: 30, weight: .heavy))

                section(
                    "What you see",
                    "For every evening of the coming week, TrackCast calls the track Heavy, Tacky, Slick or Black for the early (6–7:30), middle (7:30–9) and late (9–11) parts of the night."
                )
                section(
                    "Recent rain",
                    "We total the rain that fell at the track's exact spot in the 72 hours before 6 PM. Yesterday's rain counts most and three days ago counts least. Rain forecast earlier that day is included."
                )
                section(
                    "Drying",
                    "From the afternoon prep on, we add up how fast the surface is losing water from heat, sun and wind (reference evapotranspiration). Clay-rich soil dries slower than sandy soil."
                )
                section(
                    "Laps and the evening",
                    "Racing grinds moisture out, so each period is drier than the last. After sunset, if the air gets close to its dew point and the wind is calm, the surface can take some moisture back. We call that \"may come back.\""
                )
                section(
                    "Black (rubbered up)",
                    "Late in the night a hard, dry track can rubber up: tire rubber builds on the surface and it turns black. Weather can't see rubber directly, so we show a rubber risk (Low, Medium or High) for the late period, and only call it Black when the risk is High. Each track's tendency is learned from racers' reports."
                )
                section(
                    "Rain in the evening",
                    "If rain looks likely between 6 and 11 PM, you'll see a rain-risk warning instead of a call."
                )
                section(
                    "Confidence",
                    "Calls for tonight and tomorrow are the most reliable. Confidence drops further out, near a borderline, when rain chances are iffy, and in freezing weather."
                )
                section(
                    "Watering",
                    "We can't see what the track crew does. Watering and working the surface can change conditions from what the weather alone suggests."
                )

                Divider().overlay(Color.white.opacity(0.2))

                Text("Data sources")
                    .font(.title2.weight(.heavy))
                credit(
                    "Weather and recent rain",
                    "Weather data by Open-Meteo.com, licensed under CC BY 4.0.",
                    link: "https://open-meteo.com/"
                )
                credit(
                    "Track locations",
                    "Track locations from OpenStreetMap. © OpenStreetMap contributors, available under the Open Database License (ODbL).",
                    link: "https://www.openstreetmap.org/copyright"
                )
                credit(
                    "Soil",
                    "Soil clay content from the USDA NRCS Soil Survey Geographic Database (SSURGO), via Soil Data Access.",
                    link: "https://sdmdataaccess.sc.egov.usda.gov/"
                )
                credit(
                    "Sunset",
                    "Calculated from each track's coordinates using NOAA's solar equations.",
                    link: nil
                )
            }
            .padding(20)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.title3.weight(.bold))
            Text(body)
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func credit(_ title: String, _ body: String, link: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(body)
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let link, let url = URL(string: link) {
                Link(link.replacingOccurrences(of: "https://", with: ""), destination: url)
                    .font(.callout.weight(.semibold))
            }
        }
        .card()
    }
}
