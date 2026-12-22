import PlaybackQueue
import SwiftUI

/// Consolidated native Settings hub exposing Build 28–32 working features:
/// Private Listening, Smart DJ 3.0, Music DNA, Custom EQ Studio, Power Status & Portable Backup.
struct BitChordStudioScreen: View {
    @Environment(AppModel.self) private var app
    @State private var djPrefs = SmartDJPreferences.shared
    @State private var privateSession = PrivateListeningSession.shared
    @State private var power = PowerProfile.shared
    @State private var eqStore = CustomEqualizerPresetStore.shared
    @State private var newPresetName = ""
    @State private var exportURL: URL?
    @State private var backupMessage: String?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    MusicDNAScreen()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Music DNA").font(.body.weight(.semibold))
                            Text("Real listening personality, languages, moods & charts")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "waveform.path.ecg")
                            .foregroundStyle(.mint)
                    }
                }
            } header: {
                Text("Insights")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { privateSession.isCurrentlyActive },
                    set: { on in if on { privateSession.enable() } else { privateSession.disable() } }
                )) {
                    Label("Private Listening", systemImage: "eye.slash")
                }
                if privateSession.isCurrentlyActive {
                    Picker("Auto-expire", selection: $privateSession.expiry) {
                        ForEach(PrivateSessionExpiry.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .onChange(of: privateSession.expiry) { _, newValue in
                        privateSession.enable(expiry: newValue)
                    }
                    if let remaining = privateSession.remainingTimeFormatted {
                        LabeledContent("Time remaining", value: remaining)
                    }
                }
            } header: {
                Text("Privacy")
            } footer: {
                Text("Excludes playback from Replay stats, Music DNA and Smart DJ learning. Likes and playlist edits still work.")
            }

            Section {
                Picker("Mix", selection: $djPrefs.selectedMix) {
                    ForEach(SmartDJMix.allCases) { mix in
                        Text(mix.rawValue).tag(mix)
                    }
                }
                Picker("Personality", selection: $djPrefs.personality) {
                    ForEach(SmartDJPersonality.allCases) { persona in
                        Text(persona.rawValue).tag(persona)
                    }
                }
                Picker("Voice mode", selection: $djPrefs.voiceMode) {
                    ForEach(SmartDJVoiceMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Picker("Announcements", selection: $djPrefs.announcementFrequency) {
                    ForEach(SmartDJAnnouncementFrequency.allCases) { freq in
                        Text(freq.rawValue).tag(freq)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Familiar")
                        Spacer()
                        Text("Discovery")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Slider(value: $djPrefs.discoveryBalance, in: 0...1)
                }
            } header: {
                Text("Smart DJ 3.0")
            } footer: {
                Text("Suggested for right now: \(SmartDJMix.suggested().rawValue). All mixes run on-device using your listening history.")
            }

            Section {
                ForEach(HeadphoneTuningProfile.allCases) { profile in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(profile.rawValue).font(.subheadline.weight(.medium))
                            Text("Preamp \(Int(profile.recommendedPreampDb)) dB")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Save Copy") {
                            _ = eqStore.save(name: profile.rawValue, bandGainsDb: profile.bandGainsDb, preampDb: profile.recommendedPreampDb)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                HStack {
                    TextField("Custom preset name", text: $newPresetName)
                    Button("Save Flat") {
                        _ = eqStore.save(name: newPresetName, bandGainsDb: Array(repeating: 0, count: 10), preampDb: 0)
                        newPresetName = ""
                    }
                    .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ForEach(eqStore.presets) { preset in
                    HStack {
                        Text(preset.name)
                        Spacer()
                        Text("\(preset.bandGainsDb.count) bands")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onDelete { offsets in
                    for idx in offsets {
                        eqStore.delete(id: eqStore.presets[idx].id)
                    }
                }
            } header: {
                Text("EQ Preset Studio")
            }

            Section {
                LabeledContent("Low Power Mode", value: power.isLowPowerModeEnabled ? "On" : "Off")
                LabeledContent("Power Saving Active", value: power.shouldConserveBattery ? "Yes" : "No")
                LabeledContent("Thermal State", value: thermalLabel(power.thermalState))
                LabeledContent("Widget Reload Delay", value: power.shouldConserveBattery ? "3.0s (prefetch only)" : "1.5s (prefetch only)")
            } header: {
                Text("Battery & Performance")
            } footer: {
                Text("Play/pause widget updates remain immediate (Build 31). Speculative video warming pauses automatically in Low Power Mode, high thermal load, or constrained networks.")
            }

            Section {
                Button {
                    exportBackup()
                } label: {
                    Label("Prepare Portable Backup (JSON)", systemImage: "square.and.arrow.up")
                }
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Share Backup File", systemImage: "doc")
                    }
                }
                if let backupMessage {
                    Text(backupMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Backup & Restore")
            }
        }
        .navigationTitle("BitChord Studio")
    }

    private func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    private func exportBackup() {
        let doc = PortableBackupDocument(
            customEQPresets: eqStore.presets,
            smartDJVoiceMode: djPrefs.voiceMode,
            smartDJDefaultVibe: djPrefs.defaultVibe
        )
        do {
            let data = try doc.encodedJSON()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("BitChord-Studio-Backup.json")
            try data.write(to: url, options: .atomic)
            exportURL = url
            backupMessage = "Backup ready (\(data.count) bytes)."
        } catch {
            backupMessage = "Backup export failed: \(error.localizedDescription)"
        }
    }
}
