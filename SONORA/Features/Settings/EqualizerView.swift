import SwiftUI
import UniformTypeIdentifiers

private enum EqualizerPanel: String, CaseIterable, Hashable {
    case equalizer, tone, limit
    var title: String {
        switch self {
        case .equalizer: L("EQ")
        case .tone: L("Tone")
        case .limit: L("Limit")
        }
    }
    var symbol: String {
        switch self {
        case .equalizer: "slider.vertical.3"
        case .tone: "circle.lefthalf.filled"
        case .limit: "waveform.path.ecg"
        }
    }
}

private enum PresetSourceFilter: String, CaseIterable, Hashable {
    case all, user, builtIn
    var title: String {
        switch self {
        case .all: L("All")
        case .user: L("User")
        case .builtIn: L("Built-in")
        }
    }
}

private enum PresetModeFilter: String, CaseIterable, Hashable {
    case all, graphic, parametric
    var title: String {
        switch self {
        case .all: L("All")
        case .graphic: L("Graphic")
        case .parametric: L("Parametric")
        }
    }
}

struct EqualizerView: View {
    @Environment(SoundStore.self) private var sound
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var appSettings
    @Environment(PlayerController.self) private var player
    @Environment(\.palette) private var palette
    @State private var panel: EqualizerPanel = .equalizer
    @State private var showsPresetPicker = false
    @State private var presetSearch = ""
    @State private var presetSource: PresetSourceFilter = .all
    @State private var presetMode: PresetModeFilter = .all
    @State private var savingPreset = false
    @State private var presetName = ""
    @State private var importingPresetPack = false
    @State private var exportingPresetPack = false
    @State private var exportDocument: EqualizerPresetPackDocument?
    @State private var presetPackMessage = ""
    @State private var showsPresetPackMessage = false

    var body: some View {
        let settings = sound.settings
        let selected = settings.selectedBandIndex.clamped(0, settings.activeBandCount - 1)
        let storedBand = settings.bands[selected]
        let band = settings.mode == .smartGraphic
            ? BandConfig(frequencyHz: Equalizer.graphicFrequencies[selected], gainDb: settings.graphicGains[selected])
            : storedBand
        ScrollView {
            VStack(spacing: 18) {
                enableCard(settings.isEqEnabled)
                presetBar(settings)
                switch panel {
                case .equalizer: equalizerPanel(settings, selected: selected, band: band)
                case .tone: tonePanel(settings)
                case .limit: limitPanel
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.xxl)
        }
        .contentMargins(.bottom, router.presentedTool != nil ? AppNavigationMetrics.reservedHeight + Spacing.lg : Spacing.xxl, for: .scrollContent)
        .modifier(ToolPageAppearance()).tracksLibraryScrolling(usesUIKit: true)
        .navigationTitle(L("Equalizer"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { panelPicker }
        .alert(L("Save custom preset"), isPresented: $savingPreset) {
            TextField(L("Preset name"), text: $presetName)
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Save")) { sound.saveCustomPreset(presetName); presetName = "" }
        }
        .fileImporter(isPresented: $importingPresetPack, allowedContentTypes: [.json]) { result in
            importPresetPack(result)
        }
        .fileExporter(isPresented: $exportingPresetPack, document: exportDocument, contentType: .json,
                      defaultFilename: "SONORA EQ Presets") { result in
            if case .failure(let error) = result { showPresetPackMessage(error.localizedDescription) }
            exportDocument = nil
        }
        .sheet(isPresented: $showsPresetPicker) { presetPicker.preferredColorScheme(.dark) }
    }

    private func enableCard(_ enabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Equalizer")).font(.headline)
                    Text(enabled ? L("Active in the audio signal path") : L("Bypassed; original signal is unchanged"))
                        .font(.footnote).foregroundStyle(palette.onSurfaceVariant)
                }
                Spacer()
                Toggle(L("Equalizer"), isOn: Binding(get: { sound.settings.isEqEnabled }, set: sound.setEqEnabled))
                    .labelsHidden().disabled(player.engine.bitPerfectEnabled).accessibilityIdentifier("equalizerEnabled")
            }
            if player.engine.bitPerfectEnabled {
                Text(L("Bit-Perfect mode bypasses EQ and tone processing."))
                    .font(.footnote).foregroundStyle(palette.onSurfaceVariant)
                Button(L("Turn off Bit-Perfect to use EQ")) {
                    appSettings.bitPerfectMode = false
                    player.setBitPerfect(false)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primary)
                .accessibilityIdentifier("disableBitPerfectForEQ")
            } else if player.engine.isReady && !player.engine.hasProcessing {
                Text(L("The audio processor did not start. EQ settings are saved, but they are not being applied to playback."))
                    .font(.footnote).foregroundStyle(.red)
            }
        }
        .padding(Spacing.lg)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
    }

    private func presetBar(_ settings: SoundSettings) -> some View {
        HStack(spacing: Spacing.sm) {
            Button { showsPresetPicker = true } label: {
                HStack(spacing: Spacing.md) {
                    Image(systemName: settings.mode == .parametric ? "slider.vertical.3" : "chart.bar.xaxis")
                        .foregroundStyle(palette.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L(settings.allPresets.first { $0.id == settings.activePresetId }?.name ?? "Custom"))
                            .font(.headline).foregroundStyle(palette.onSurface)
                        Text(settings.mode == .parametric ? L("Parametric preset") : L("Graphic preset"))
                            .font(.caption).foregroundStyle(palette.onSurfaceVariant)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(palette.onSurfaceVariant)
                }
                .padding(Spacing.lg)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("openEqualizerPresets")
            Menu {
                Button(L("Save custom preset"), systemImage: "square.and.arrow.down") { savingPreset = true }
                Button(L("Import preset file"), systemImage: "square.and.arrow.down.on.square") { importingPresetPack = true }
                Button(L("Export custom presets"), systemImage: "square.and.arrow.up", action: exportPresetPack)
                    .disabled(settings.customPresets.isEmpty)
                if !settings.customPresets.isEmpty {
                    Menu(L("Delete custom preset")) {
                        ForEach(settings.customPresets) { preset in
                            Button(preset.name, role: .destructive) { sound.deleteCustomPreset(preset.id) }
                        }
                    }
                }
                Divider()
                Button(L("Reset to Flat"), systemImage: "arrow.counterclockwise") { sound.resetToFlat() }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3).foregroundStyle(palette.onSurfaceVariant)
                    .frame(width: 42, height: 48).contentShape(Rectangle())
            }
            .accessibilityLabel(L("Equalizer options"))
        }
        .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        .alert(L("EQ preset packs"), isPresented: $showsPresetPackMessage) {
            Button(L("OK"), role: .cancel) {}
        } message: { Text(presetPackMessage) }
    }

    @ViewBuilder private func equalizerPanel(_ settings: SoundSettings, selected: Int, band: BandConfig) -> some View {
        if settings.mode == .parametric {
            EqCurve(settings: settings, selected: selected, onSelect: sound.setSelectedBandIndex,
                    onDrag: { i, hz, gain in sound.setBandFrequencyAndGain(i, hz, gain) })
                .frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
                .accessibilityIdentifier("equalizerResponseCurve")
        } else {
            graphicCurve(settings)
                .frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        }

        ScrollView(.horizontal) {
            HStack(spacing: Spacing.sm) {
                ForEach(0..<settings.activeBandCount, id: \.self) { index in
                    bandCard(settings, index: index, selected: selected)
                }
                if settings.mode == .parametric && settings.activeBandCount < Equalizer.bandCount {
                    Button {
                        sound.setActiveBandCount(settings.activeBandCount + 1)
                        sound.setSelectedBandIndex(settings.activeBandCount)
                    } label: {
                        Label(L("Add band"), systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 112, height: 94)
                            .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
        .disabled(!settings.isEqEnabled)

        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack {
                Text(L("Band %d", selected + 1)).font(.headline)
                Spacer()
                if settings.mode == .parametric {
                    Menu {
                        Button(L("Bell filter")) { sound.setFilterType(selected, .peaking) }
                        Button(L("Low shelf")) { sound.setFilterType(selected, .lowShelf) }
                        Button(L("High shelf")) { sound.setFilterType(selected, .highShelf) }
                    } label: {
                        Label(L(band.filterType.rawValue), systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.medium))
                    }
                }
            }
            labeledSlider(L("Gain"), value: formatGain(band.gainDb),
                          binding: Binding(get: { settings.mode == .smartGraphic ? settings.graphicGains[selected] : band.gainDb },
                                           set: { if settings.mode == .smartGraphic { sound.setGraphicBandGain(selected, $0) } else { sound.setBandGain(selected, $0) } }),
                          range: Equalizer.minGainDb...Equalizer.maxGainDb)
            if settings.mode == .parametric {
                labeledSlider(L("Frequency"), value: formatFrequency(band.frequencyHz),
                              binding: Binding(get: { frequencyToNormalized(band.frequencyHz) },
                                               set: { sound.setBandFrequency(selected, normalizedToFrequency($0)) }), range: 0...1)
                labeledSlider("Q", value: String(format: "%.2f", band.q),
                              binding: Binding(get: { band.q }, set: { sound.setBandQ(selected, $0) }),
                              range: Equalizer.minQ...Equalizer.maxQ)
            }
        }
        .padding(Spacing.lg)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        .disabled(!settings.isEqEnabled)
        .accessibilityIdentifier("selectedEqualizerBandControls")
    }

    private func bandCard(_ settings: SoundSettings, index: Int, selected: Int) -> some View {
        let gain = settings.mode == .smartGraphic ? settings.graphicGains[index] : settings.bands[index].gainDb
        let frequency = settings.mode == .smartGraphic ? Equalizer.graphicFrequencies[index] : settings.bands[index].frequencyHz
        let band = settings.bands[index]
        return Button { sound.setSelectedBandIndex(index) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(index + 1)").font(.caption.weight(.bold))
                    Spacer()
                    Image(systemName: band.filterType == .peaking ? "circle.fill" : "line.3.horizontal.decrease")
                        .font(.caption2)
                }
                Spacer(minLength: 3)
                Text(formatGain(gain)).font(.headline.monospacedDigit())
                Text(formatFrequency(frequency))
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .foregroundStyle(index == selected ? palette.onPrimary : palette.onSurface)
            .padding(Spacing.md)
            .frame(width: 98, height: 94, alignment: .leading)
            .background(index == selected ? palette.primary : palette.surface,
                        in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Band %d, %@, %@", index + 1, formatFrequency(frequency), formatGain(gain)))
        .accessibilityIdentifier("equalizerBand.\(index)")
    }

    private func graphicCurve(_ settings: SoundSettings) -> some View {
        GeometryReader { geometry in
            let gains = settings.graphicGains
            Canvas { context, size in
                var base = Path(); base.move(to: CGPoint(x: 0, y: size.height / 2)); base.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(base, with: .color(palette.outline.opacity(0.5)), lineWidth: 1)
                var curve = Path()
                for index in gains.indices {
                    let x = size.width * CGFloat(index) / CGFloat(max(gains.count - 1, 1))
                    let y = size.height * (1 - CGFloat(gains[index] - Equalizer.minGainDb) / CGFloat(Equalizer.maxGainDb - Equalizer.minGainDb))
                    if index == 0 { curve.move(to: CGPoint(x: x, y: y)) } else { curve.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(curve, with: .color(palette.primary), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
            .overlay(alignment: .topLeading) { Text(L("Graphic EQ")).font(.caption.weight(.semibold)).foregroundStyle(palette.onSurfaceVariant).padding(Spacing.md) }
        }
    }

    private func tonePanel(_ settings: SoundSettings) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text(L("Tone controls")).font(.title3.weight(.semibold))
            toneControl(L("Bass"), value: settings.bassDb, binding: Binding(get: { settings.bassDb }, set: sound.setBassGain))
            toneControl(L("Treble"), value: settings.trebleDb, binding: Binding(get: { settings.trebleDb }, set: sound.setTrebleGain))
        }
        .padding(Spacing.lg)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        .disabled(!settings.isEqEnabled)
    }

    private func toneControl(_ title: String, value: Float, binding: Binding<Float>) -> some View {
        VStack(spacing: Spacing.sm) {
            HStack { Text(title).font(.headline); Spacer(); Text(formatGain(value)).foregroundStyle(palette.primary).monospacedDigit() }
            Slider(value: binding, in: Equalizer.minToneDb...Equalizer.maxToneDb)
        }
    }

    private var limitPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Label(L("Automatic headroom"), systemImage: "waveform.path.ecg").font(.title3.weight(.semibold))
            HStack { Text(L("Preamp")); Spacer(); Text(formatGain(sound.automaticPreampDb)).monospacedDigit().foregroundStyle(palette.primary) }
            Text(L("SONORA lowers preamp gain when EQ boosts could clip. It preserves your EQ curve and is separate from a peak limiter."))
                .font(.footnote).foregroundStyle(palette.onSurfaceVariant)
        }
        .padding(Spacing.lg)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
    }

    private var panelPicker: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(EqualizerPanel.allCases, id: \.self) { item in
                Button { panel = item } label: {
                    Label(item.title, systemImage: item.symbol)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(panel == item ? palette.onPrimary : palette.onSurfaceVariant)
                        .background(panel == item ? palette.primary : palette.surface, in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Spacing.lg).padding(.vertical, Spacing.sm)
        .background(palette.background.opacity(0.97))
    }

    private var presetPicker: some View {
        let visible = sound.settings.allPresets.filter { preset in
            let isUser = preset.isCustom
            let sourceMatches = presetSource == .all || (presetSource == .user ? isUser : !isUser)
            let mode = preset.mode ?? .parametric
            let modeMatches = presetMode == .all || (presetMode == .graphic ? mode == .smartGraphic : mode == .parametric)
            return sourceMatches && modeMatches && (presetSearch.isEmpty || preset.name.localizedCaseInsensitiveContains(presetSearch))
        }
        return NavigationStack {
            List {
                Section {
                    Picker(L("Source"), selection: $presetSource) {
                        ForEach(PresetSourceFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    Picker(L("EQ mode"), selection: $presetMode) {
                        ForEach(PresetModeFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Section {
                    ForEach(visible) { preset in
                        Button {
                            sound.applyPreset(preset.id)
                            showsPresetPicker = false
                        } label: {
                            HStack(spacing: Spacing.md) {
                                Image(systemName: preset.mode == .smartGraphic ? "chart.bar.xaxis" : "slider.vertical.3")
                                    .foregroundStyle(palette.primary).frame(width: 26)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.name).foregroundStyle(palette.onSurface)
                                    Text(preset.isCustom ? L("User preset") : L("Built-in preset"))
                                        .font(.caption).foregroundStyle(palette.onSurfaceVariant)
                                }
                                Spacer()
                                if sound.settings.activePresetId == preset.id { Image(systemName: "checkmark").foregroundStyle(palette.primary) }
                            }
                        }.buttonStyle(.plain)
                    }
                    if visible.isEmpty { Text(L("No matching presets")).foregroundStyle(palette.onSurfaceVariant) }
                }
            }
            .searchable(text: $presetSearch, prompt: L("Search presets"))
            .scrollContentBackground(.hidden)
            .background(palette.background)
            .navigationTitle(L("Presets"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { showsPresetPicker = false } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func exportPresetPack() {
        guard !sound.settings.customPresets.isEmpty else { return }
        exportDocument = EqualizerPresetPackDocument(pack: EqualizerPresetPack(presets: sound.settings.customPresets))
        exportingPresetPack = true
    }

    private func importPresetPack(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let presets: [EqPreset]
            if let pack = try? JSONDecoder().decode(EqualizerPresetPack.self, from: data),
               let checked = try? pack.validatedPresets() {
                presets = checked
            } else {
                presets = try PowerampPresetImporter.decode(data)
            }
            let count = sound.importCustomPresets(presets)
            guard count > 0 else { throw PresetPackError.invalidCount }
            showPresetPackMessage(L("Imported %d presets. SONORA keeps its automatic anti-clipping preamp.", count))
        } catch {
            showPresetPackMessage(error.localizedDescription)
        }
    }

    private func showPresetPackMessage(_ message: String) {
        presetPackMessage = message
        showsPresetPackMessage = true
    }

    private func labeledSlider(_ label: String, value: String, binding: Binding<Float>, range: ClosedRange<Float>) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack { Text(label); Spacer(); Text(value).foregroundStyle(palette.primary).monospacedDigit() }
            Slider(value: binding, in: range)
        }
    }
    private func frequencyToNormalized(_ hz: Float) -> Float {
        (log10(hz.clamped(Equalizer.minFreqHz, Equalizer.maxFreqHz)) - log10(Equalizer.minFreqHz)) /
            (log10(Equalizer.maxFreqHz) - log10(Equalizer.minFreqHz))
    }
    private func normalizedToFrequency(_ norm: Float) -> Float {
        pow(10, log10(Equalizer.minFreqHz) + norm.clamped(0, 1) *
            (log10(Equalizer.maxFreqHz) - log10(Equalizer.minFreqHz)))
    }
    private func formatFrequency(_ hz: Float) -> String {
        if hz >= 1000 {
            let khz = (hz / 1000 * 10).rounded() / 10
            return khz.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz)
        }
        return "\(Int(hz.rounded())) Hz"
    }
    private func formatGain(_ db: Float) -> String { (db > 0 ? "+" : "") + String(format: "%.1f dB", db) }
}

/// The combined response of the active bands, with a draggable numbered node per band.
private struct EqCurve: View {
    let settings: SoundSettings
    let selected: Int
    let onSelect: (Int) -> Void
    let onDrag: (Int, Float, Float) -> Void
    @Environment(\.palette) private var palette
    @State private var dragged: Int?

    private static let minFreq: Float = 20
    private static let maxFreq: Float = 20_000
    private static let points: [Float] = (0..<120).map { i in
        let low = log10(minFreq), high = log10(maxFreq)
        return pow(10, low + Float(i) / 119 * (high - low))
    }

    var body: some View {
        let response = EqKernel.response(of: settings, at: Self.points)
        GeometryReader { geometry in
            let size = geometry.size
            Canvas { context, _ in
                for db: Float in [12, 6, 0, -6, -12] {
                    var line = Path()
                    let y = gainToY(db, size.height)
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(line, with: .color(palette.outline.opacity(db == 0 ? 0.8 : 0.35)), lineWidth: db == 0 ? 1.5 : 1)
                }
                for hz: Float in [60, 250, 1000, 4000, 12000] {
                    var line = Path()
                    let x = freqToX(hz, size.width)
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(line, with: .color(palette.outline.opacity(0.35)), lineWidth: 1)
                }
                var curve = Path()
                for (i, hz) in Self.points.enumerated() {
                    let point = CGPoint(x: freqToX(hz, size.width), y: gainToY(response[i], size.height))
                    if i == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
                }
                context.stroke(curve, with: .color(palette.primary), lineWidth: 3)
                for index in 0..<settings.activeBandCount {
                    let band = settings.bands[index]
                    let center = CGPoint(x: freqToX(band.frequencyHz, size.width), y: gainToY(band.gainDb, size.height))
                    let isSelected = index == selected
                    if isSelected {
                        context.fill(Path(ellipseIn: CGRect(x: center.x - 16, y: center.y - 16, width: 32, height: 32)),
                                     with: .color(palette.surfaceVariant))
                        context.fill(Path(ellipseIn: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20)), with: .color(palette.primary))
                    } else {
                        context.stroke(Path(ellipseIn: CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)),
                                       with: .color(palette.primary), lineWidth: 2)
                    }
                    context.draw(Text("\(index + 1)").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isSelected ? palette.onPrimary : palette.primary), at: center)
                }
            }
            .background(palette.onSurface.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragged == nil {
                            dragged = nearest(to: value.startLocation, in: size)
                            if let dragged { onSelect(dragged) }
                        }
                        guard let dragged, value.translation != .zero else { return }
                        onDrag(dragged, xToFreq(value.location.x, size.width), yToGain(value.location.y, size.height))
                    }
                    .onEnded { _ in dragged = nil }
            )
            .disabled(!settings.isEqEnabled)
            .accessibilityLabel("Equalizer curve")
        }
    }

    private func nearest(to point: CGPoint, in size: CGSize) -> Int? {
        var best: Int?
        var bestDistance: CGFloat = 48
        for index in 0..<settings.activeBandCount {
            let band = settings.bands[index]
            let distance = hypot(point.x - freqToX(band.frequencyHz, size.width), point.y - gainToY(band.gainDb, size.height))
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        return best
    }

    private func freqToX(_ hz: Float, _ width: CGFloat) -> CGFloat {
        let low = log10(Self.minFreq), high = log10(Self.maxFreq)
        return CGFloat((log10(hz.clamped(Self.minFreq, Self.maxFreq)) - low) / (high - low)) * width
    }

    private func xToFreq(_ x: CGFloat, _ width: CGFloat) -> Float {
        let low = log10(Self.minFreq), high = log10(Self.maxFreq)
        return pow(10, low + Float(x / max(width, 1)).clamped(0, 1) * (high - low))
    }

    private func gainToY(_ db: Float, _ height: CGFloat) -> CGFloat {
        CGFloat((Equalizer.maxGainDb - db.clamped(Equalizer.minGainDb, Equalizer.maxGainDb)) / (Equalizer.maxGainDb - Equalizer.minGainDb)) * height
    }

    private func yToGain(_ y: CGFloat, _ height: CGFloat) -> Float {
        (Equalizer.maxGainDb - Float(y / max(height, 1)) * (Equalizer.maxGainDb - Equalizer.minGainDb)).clamped(Equalizer.minGainDb, Equalizer.maxGainDb)
    }
}
