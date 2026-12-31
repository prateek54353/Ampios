import Foundation
import SwiftUI

/// Poweramp-style queue sheet kept separate from NowPlayingView so the player surface and
/// the queue surface can evolve independently.
///
/// Integration: replace `QueueSheet()` at the Now Playing call site with
/// `PowerampQueueSheet()`, then remove the old embedded QueueSheet declaration.
struct PowerampQueueSheet: View {
    @Environment(PlayerController.self) private var player
    @Environment(LibraryActions.self) private var actions
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var page: QueuePage = .upNext
    @State private var isEditing = true
    @State private var savingName = ""
    @State private var showingSaveAlert = false
    @State private var feedback: String?
    @State private var feedbackID = UUID()

    private enum QueuePage: Hashable {
        case upNext
        case history
    }

    var body: some View {
        let state = player.state

        NavigationStack {
            VStack(spacing: 0) {
                pagePicker(count: state.queue.count)

                if page == .upNext {
                    queueContent(state)
                } else {
                    historyContent(state)
                }
            }
            .modifier(ToolPageAppearance())
            .navigationTitle(L("Queue"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Done")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if page == .upNext {
                        Button(isEditing ? L("Done") : L("Edit")) {
                            withAnimation(.easeInOut(duration: 0.2)) { isEditing.toggle() }
                        }
                        .disabled(state.queue.isEmpty)
                    }
                }
            }
            .alert(L("Save queue as playlist"), isPresented: $showingSaveAlert) {
                TextField(L("Name"), text: $savingName)
                Button(L("Cancel"), role: .cancel) {}
                Button(L("Save")) {
                    actions.createPlaylist(savingName, songs: player.state.queue.map(\.song))
                    savingName = ""
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let feedback {
                Toast(text: feedback)
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.bottom, Spacing.md)
                    .allowsHitTesting(false)
            }
        }
        .task(id: feedbackID) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            feedback = nil
        }
        .presentationDetents([.medium, .large])
    }

    private func pagePicker(count: Int) -> some View {
        Picker(L("Queue page"), selection: $page) {
            Text(L("Up next (%d)", count)).tag(QueuePage.upNext)
            Text(L("History")).tag(QueuePage.history)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.sm)
    }

    private func queueContent(_ state: PlaybackState) -> some View {
        VStack(spacing: 0) {
            queueHeader(state)

            if state.queue.isEmpty {
                emptyState(message: L("The playback queue is empty."), icon: "list.number")
            } else {
                List {
                    if let current = state.currentEntry {
                        Section {
                            Button { player.skipToQueueItem(state.currentIndex) } label: {
                                QueueTrackRow(
                                    entry: current,
                                    index: state.currentIndex,
                                    isCurrent: true,
                                    isPast: false,
                                    isEditing: false,
                                    palette: palette
                                )
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(palette.primary.opacity(0.11))
                            .listRowSeparator(.hidden)
                        } header: {
                            queueSectionLabel(L("Playing now"), icon: "waveform.circle.fill")
                        }
                    }

                    let upcoming = Array(state.queue.enumerated().dropFirst(max(state.currentIndex + 1, 0)))
                    Section {
                        if upcoming.isEmpty {
                            Text(L("No more tracks in the queue"))
                                .font(.subheadline)
                                .foregroundStyle(palette.onSurfaceVariant)
                                .listRowBackground(palette.background)
                                .listRowSeparator(.hidden)
                        } else {
                            ForEach(upcoming, id: \.element.id) { index, entry in
                                Button { player.skipToQueueItem(index) } label: {
                                    QueueTrackRow(
                                        entry: entry,
                                        index: index,
                                        isCurrent: false,
                                        isPast: false,
                                        isEditing: isEditing,
                                        palette: palette
                                    )
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(palette.background)
                                .listRowSeparator(.hidden)
                            }
                            .onDelete { offsets in
                                offsets.sorted(by: >).forEach { offset in
                                    player.removeFromQueue(state.currentIndex + 1 + offset)
                                }
                            }
                            .onMove { source, destination in
                                moveUpcoming(source: source, destination: destination, state: state)
                            }
                        }
                    } header: {
                        queueSectionLabel(L("Up next"), icon: "text.line.first.and.arrowtriangle.forward")
                    }

                    let played = Array(state.queue.enumerated().prefix(max(state.currentIndex, 0)))
                    if !played.isEmpty {
                        Section {
                            ForEach(played, id: \.element.id) { index, entry in
                                Button { player.skipToQueueItem(index) } label: {
                                    QueueTrackRow(
                                        entry: entry,
                                        index: index,
                                        isCurrent: false,
                                        isPast: true,
                                        isEditing: false,
                                        palette: palette
                                    )
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(palette.background)
                                .listRowSeparator(.hidden)
                            }
                        } header: {
                            queueSectionLabel(L("Played"), icon: "checkmark.circle")
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(isEditing ? .active : .inactive))
            }
        }
    }

    private func queueHeader(_ state: PlaybackState) -> some View {
        HStack(spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Queue"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(palette.onSurface)
                Text(queueSummary(state))
                    .font(.caption)
                    .foregroundStyle(palette.onSurfaceVariant)
            }

            Spacer(minLength: Spacing.sm)

            Button {
                guard player.shuffleUpcoming() else {
                    showFeedback(L("Fewer than two songs are coming up"))
                    return
                }
                showFeedback(L("Upcoming tracks shuffled"))
            } label: {
                Image(systemName: "shuffle")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
            }
            .disabled(state.queue.count - max(state.currentIndex + 1, 0) < 2)
            .accessibilityLabel(L("Shuffle upcoming"))

            Menu {
                Button { isEditing = true } label: {
                    Label(L("Reorder queue"), systemImage: "arrow.up.arrow.down")
                }
                Button { showingSaveAlert = true } label: {
                    Label(L("Save as playlist"), systemImage: "square.and.arrow.down")
                }
                Button {
                    showFeedback(player.undoQueueRemoval() ? L("Removal undone") : L("Nothing to undo"))
                } label: {
                    Label(L("Undo removal"), systemImage: "arrow.uturn.backward")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel(L("Queue options"))
        }
        .foregroundStyle(palette.onSurface)
        .padding(.horizontal, Spacing.gutter)
        .padding(.bottom, Spacing.xs)
    }

    private func historyContent(_ state: PlaybackState) -> some View {
        List {
            if state.history.isEmpty {
                emptyStateRow(message: L("Songs you play this session show up here."), icon: "clock")
            } else {
                ForEach(state.history) { entry in
                    HStack(spacing: Spacing.sm) {
                        QueueTrackRow(
                            entry: QueueEntry(song: entry.song),
                            index: nil,
                            isCurrent: false,
                            isPast: false,
                            isEditing: false,
                            palette: palette
                        )
                        Button { player.playFromHistory(entry.entryId) } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.primary)
                        .accessibilityLabel(L("Play %@ again", entry.song.title))
                    }
                    .listRowBackground(palette.background)
                    .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func moveUpcoming(source: IndexSet, destination: Int, state: PlaybackState) {
        guard let sourceIndex = source.first else { return }
        let start = max(state.currentIndex + 1, 0)
        let from = start + sourceIndex
        let targetOffset = destination > sourceIndex ? destination - 1 : destination
        let to = start + targetOffset
        player.reorder(from: from, to: to)
    }

    private func queueSummary(_ state: PlaybackState) -> String {
        let upcoming = max(state.queue.count - max(state.currentIndex + 1, 0), 0)
        return L("%d tracks · %d upcoming", state.queue.count, upcoming)
    }

    private func queueSectionLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.bold))
            .foregroundStyle(palette.onSurfaceVariant)
            .textCase(.uppercase)
            .listRowInsets(EdgeInsets(top: Spacing.md, leading: Spacing.gutter, bottom: Spacing.xs, trailing: Spacing.gutter))
    }

    private func emptyState(message: String, icon: String) -> some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundStyle(palette.onSurfaceVariant)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Spacing.xxl)
    }

    private func emptyStateRow(message: String, icon: String) -> some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: icon).font(.system(size: 30))
            Text(message).font(.subheadline).multilineTextAlignment(.center)
        }
        .foregroundStyle(palette.onSurfaceVariant)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xxl)
        .listRowBackground(palette.background)
        .listRowSeparator(.hidden)
    }

    private func showFeedback(_ text: String) {
        feedback = text
        feedbackID = UUID()
    }
}

private struct QueueTrackRow: View {
    let entry: QueueEntry
    let index: Int?
    let isCurrent: Bool
    let isPast: Bool
    let isEditing: Bool
    let palette: AppPalette

    var body: some View {
        HStack(spacing: Spacing.md) {
            SongArtworkView(song: entry.song, maxPixels: 144)
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Spacing.sm) {
                    Text(entry.song.title)
                        .font(.subheadline.weight(isCurrent ? .bold : .semibold))
                        .foregroundStyle(isCurrent ? palette.primary : palette.onSurface)
                        .lineLimit(1)
                    if isCurrent {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.primary)
                    }
                }
                Text(entry.song.artist)
                    .font(.caption)
                    .foregroundStyle(isCurrent ? palette.onSurface : palette.onSurfaceVariant)
                    .lineLimit(1)
                Text(entry.song.album)
                    .font(.caption2)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .lineLimit(1)
            }

            Spacer(minLength: Spacing.xs)

            VStack(alignment: .trailing, spacing: Spacing.xs) {
                if let index {
                    Text(String(format: "%02d", index + 1))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isCurrent ? palette.primary : palette.onSurfaceVariant)
                }
                Text(formatDuration(entry.song.durationMs))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.onSurfaceVariant)
            }

            if isEditing && !isCurrent {
                Image(systemName: "line.3.horizontal")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(palette.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Spacing.xs)
        .opacity(isPast ? 0.55 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(trackAccessibilityLabel)
    }

    private var trackAccessibilityLabel: String {
        let position = index.map { L("Track %d", $0 + 1) } ?? ""
        return [position, entry.song.title, entry.song.artist, entry.song.album].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
