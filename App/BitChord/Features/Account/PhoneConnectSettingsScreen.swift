import SwiftUI

/// Explicitly enables a local-network speaker; the system may suspend the listener in background.
struct PhoneConnectSettingsScreen: View {
    let service: PhoneConnectService

    var body: some View {
        List {
            Section {
                Toggle("Allow remote control", isOn: Binding(
                    get: { service.enabled },
                    set: { if $0 { service.start() } else { service.stop() } }
                ))
                LabeledContent("Status", value: service.status)
                if let name = service.connectedName {
                    LabeledContent("Connected device", value: name)
                    Button(L10n.disconnect, role: .destructive) { service.disconnect() }
                }
            } footer: {
                Text("Experimental: control playback on this iPhone from a compatible BitChord desktop app on the same local network. Keep BitChord open during pairing. Playback transfer and background availability are not guaranteed.")
            }
            if let request = service.pairing {
                Section("Pairing request") {
                    Text(request.name)
                    Text(request.code)
                        .font(.largeTitle.monospacedDigit())
                        .accessibilityLabel("Pairing code " + request.code)
                    Text("Compare the six-digit code with the other device. Approve only if both codes match.")
                    Button("Codes match") { service.decide(accept: true) }
                    Button("Decline", role: .destructive) { service.decide(accept: false) }
                }
            }
            if !service.savedPeers.isEmpty {
                Section("Paired devices") {
                    ForEach(service.savedPeers.keys.sorted(), id: \.self) { id in
                        HStack {
                            Text(service.savedPeers[id] ?? id)
                            Spacer()
                            Button("Forget", role: .destructive) { service.forget(id) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .navigationTitle("BitChord Connect")
        .navigationBarTitleDisplayMode(.inline)
    }
}
