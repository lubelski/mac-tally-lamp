import MacTallyLampCore
import SwiftUI

/// Settings, Guidance: the whole text an agent reads when it connects, read-only, in its three
/// parts. Every word comes from `AgentGuidance`, which the MCP server sends, so the pane shows
/// exactly what agents get. The resources part is written from the Resources list.
struct GuidanceSettingsView: View {
    let service: LampService
    /// False draws the whole page without a scroll view, for `--render-previews`.
    var scrolls = true

    var body: some View {
        if scrolls {
            ScrollView { page }
        } else {
            page
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Guidance").font(.headline)
                Text("What every agent reads when it connects.").foregroundStyle(.secondary)
            }
            part("About sharing") {
                Text(AgentGuidance.about).fixedSize(horizontal: false, vertical: true)
            }
            part("Resources on this Mac", tag: "Written from Resources") {
                let resources = service.claims.resources
                if resources.isEmpty {
                    Text(AgentGuidance.emptyList)
                } else {
                    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
                        ForEach(resources) { resource in
                            GridRow {
                                HStack(spacing: 6) {
                                    Image(nsImage: MenuBarDot.swatch(resource.shows))
                                    Text(resource.key).font(.callout.monospaced())
                                }
                                .gridColumnAlignment(.leading)
                                Text(AgentGuidance.entry(resource))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            part("Rules") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AgentGuidance.rules, id: \.self) { rule in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•")
                            Text(rule).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Text("Written by Tally Lamp. It can be viewed here, not edited.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One part: its heading, an optional tag beside it, and its text in a box.
    private func part(_ title: String, tag: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title).font(.subheadline.weight(.semibold))
                if let tag {
                    Text(tag)
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
            }
            GroupBox {
                content()
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            }
        }
    }
}
