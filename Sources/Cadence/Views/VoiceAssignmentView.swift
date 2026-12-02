import CadenceCore
import SwiftUI

/// Hinweis über dem Transkript: Es gibt noch Stimmen ohne Namen.
struct VoiceAssignmentPrompt: View {
    let unassigned: Int
    let total: Int
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "person.wave.2.fill").font(.title3).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(unassigned == 1
                     ? String(localized: "Eine Stimme hat noch keinen Namen")
                     : String(localized: "\(unassigned) von \(total) Stimmen haben noch keinen Namen"))
                    .font(.callout.weight(.semibold))
                Text("Kurz reinhören und zuordnen – das gilt fürs ganze Gespräch, und Cadence erkennt die Stimme beim nächsten Mal selbst.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Stimmen zuordnen", action: action)
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Nach dem Gespräch: pro erkannter Stimme ein paar Hörproben anhören und einen Namen vergeben.
struct VoiceAssignmentSheet: View {
    @Binding var session: Session
    @ObservedObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    /// Reihenfolge beim Öffnen merken, damit Karten beim Zuordnen nicht herumspringen.
    @State private var order: [Int] = []

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Wer hat gesprochen?").font(.system(.title2, design: .rounded).weight(.bold))
                Text(player.isAvailable
                     ? String(localized: "Hör in jede Stimme kurz rein und gib ihr einen Namen. Dein Mikrofon ist immer du.")
                     : String(localized: "Die Audioaufnahme fehlt, deshalb gibt es keine Hörproben. Die Sätze helfen trotzdem beim Zuordnen."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            Divider()

            ScrollView {
                VStack(spacing: 12) {
                    ForEach(order, id: \.self) { cluster in
                        VoiceCard(session: $session, player: player, cluster: cluster)
                    }
                }
                .padding(20)
            }

            Divider()

            HStack {
                let open = session.unassignedClusterIDs.count
                if open > 0 {
                    Text(open == 1 ? String(localized: "Noch eine Stimme offen") : String(localized: "Noch \(open) Stimmen offen"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Alle Stimmen zugeordnet", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                Spacer()
                Button(open > 0 ? String(localized: "Später") : String(localized: "Fertig")) {
                    player.stop()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 460, idealHeight: 620)
        .onAppear {
            // Offene Stimmen zuerst, dann nach Redezeit.
            let unassigned = Set(session.unassignedClusterIDs)
            order = session.clusterIDs.sorted { a, b in
                let openA = unassigned.contains(a), openB = unassigned.contains(b)
                if openA != openB { return openA }
                return session.speakingTime(ofCluster: a) > session.speakingTime(ofCluster: b)
            }
        }
        .onDisappear { player.stop() }
    }
}

/// Eine Stimme: Hörproben + Name.
private struct VoiceCard: View {
    @Binding var session: Session
    @ObservedObject var player: AudioPlayer
    let cluster: Int

    @EnvironmentObject private var voices: VoiceProfileStore
    @State private var typedName = ""
    @State private var playingSample: UUID?

    private var assignedID: UUID? {
        guard let id = session.clusterAssignments[cluster], session.person(id) != nil else { return nil }
        return id
    }

    /// Personen, die auf der Gegenseite sprechen können (alle außer dir).
    private var candidates: [Person] {
        session.people.filter { !$0.isMicrophoneOwner }
    }

    /// Bekannte Namen aus früheren Gesprächen, die zur Eingabe passen.
    private var suggestions: [Contact] {
        let query = typedName.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        let present = Set(session.people.map { $0.name.lowercased() })
        return Array(voices.contacts
            .filter { !present.contains($0.name.lowercased()) && $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name < $1.name }
            .prefix(4))
    }

    var body: some View {
        let samples = session.voiceSamples(forCluster: cluster)
        let color = assignedID == nil ? Color.orange : session.color(for: assignedID)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Avatar(name: session.person(assignedID)?.name ?? "?", color: color, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.person(assignedID)?.name ?? String(localized: "Stimme \(cluster + 1)"))
                        .font(.headline)
                    Text("Spricht \(TimeFormat.duration(session.speakingTime(ofCluster: cluster)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if session.recognizedClusters?[cluster] != nil, assignedID != nil {
                    Label("Wiedererkannt", systemImage: "waveform")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(samples) { sample in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button {
                        play(sample)
                    } label: {
                        Image(systemName: isPlaying(sample) ? "stop.circle.fill" : "play.circle.fill")
                            .font(.title3)
                            .foregroundStyle(player.isAvailable ? Theme.accent : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(!player.isAvailable)
                    .help("Ab \(TimeFormat.clock(sample.start)) anhören")
                    Text("„\(sample.text)“")
                        .font(.callout)
                        .lineLimit(2)
                        .foregroundStyle(.primary.opacity(0.85))
                }
            }

            FlowLayout(spacing: 6) {
                ForEach(candidates) { person in
                    chip(person.name, color: session.color(for: person.id), selected: assignedID == person.id) {
                        session.assign(cluster: cluster, to: assignedID == person.id ? nil : person.id)
                    }
                }
                ForEach(suggestions) { contact in
                    chip(contact.name, color: .gray, selected: false) { add(contact.name, partyName: contact.partyName) }
                }
                HStack(spacing: 4) {
                    Image(systemName: "person.badge.plus").foregroundStyle(Theme.accent)
                    TextField("Neuer Name + ⏎", text: $typedName)
                        .textFieldStyle(.plain)
                        .frame(width: 140)
                        .onSubmit { add(typedName, partyName: nil) }
                }
                .font(.caption)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .overlay(Capsule().strokeBorder(.quaternary, lineWidth: 1))
            }
        }
        .padding(14)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(color.opacity(0.25), lineWidth: 1))
    }

    private func chip(_ name: String, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? color : .secondary)
                Text(name).lineLimit(1)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(selected ? 0.22 : 0.1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func add(_ rawName: String, partyName: String?) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        // Partei aus früheren Gesprächen übernehmen, sonst die Gegenseite (zweite Partei).
        let party = partyName.flatMap { wanted in session.parties.first { $0.name.caseInsensitiveCompare(wanted) == .orderedSame } }
            ?? session.parties.dropFirst().first ?? session.parties.first
        let person = session.addPerson(named: name, partyID: party?.id)
        session.assign(cluster: cluster, to: person.id)
        typedName = ""
    }

    private func isPlaying(_ sample: TranscriptSegment) -> Bool {
        player.isPlaying && playingSample == sample.id
    }

    private func play(_ sample: TranscriptSegment) {
        if isPlaying(sample) {
            player.stop()
            playingSample = nil
            return
        }
        playingSample = sample.id
        player.play(from: sample.start, duration: min(max(sample.duration, 2), 8))
    }
}
