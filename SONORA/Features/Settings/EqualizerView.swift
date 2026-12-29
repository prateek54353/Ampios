import SwiftUI
import UniformTypeIdentifiers

struct EqualizerView: View {
    @Environment(SoundStore.self) private var sound
    @Environment(AppRouter.self) private var router
    @Environment(\.palette) private var palette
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
        let band = settings.bands[selected]
        Form {
            Section {
                Toggle(isOn: Binding(get: { settings.isEqEnabled }, set: sound.setEqEnabled)) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Equalizer"))
                        Text(settings.isEqEnabled ? L("Active in the audio signal path") : L("Bypassed; original signal is unchanged"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("equalizerEnabled")
            }.toolSectionAppearance()
            Section(L("Equalizer mode")) {
                Picker(L("Mode"), selection: Binding(get: { settings.mode }, set: sound.setMode)) {
                    Text(L("Parametric")).tag(EqualizerMode.parametric)
                    Text(L("Smart Graphic")).tag(EqualizerMode.smartGraphic)
                }.pickerStyle(.segmented)
            }.toolSectionAppearance()
            Section(L("Preset & curve")) {
                HStack {
                    Menu {
                        ForEach(settings.allPresets) { preset in Button(L(preset.name)) { sound.applyPreset(preset.id) } }
                        if !settings.customPresets.isEmpty {
                            Menu(L("Delete a custom preset")) {
                                ForEach(settings.customPresets) { preset in
                                    Button(preset.name, role: .destructive) { sound.deleteCustomPreset(preset.id) }
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Text(L("Preset")); Spacer()
                            Text(L(settings.allPresets.first { $0.id == settings.activePresetId }?.name ?? "Custom")).foregroundStyle(.secondary)
                            Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button { savingPreset = true } label: { Image(systemName: "square.and.arrow.down") }.buttonStyle(.borderless)
                    Button { sound.resetToFlat() } label: { Image(systemName: "arrow.counterclockwise") }.buttonStyle(.borderless)
                }
                if settings.mode == .parametric {
                    EqCurve(settings: settings, selected: selected, onSelect: sound.setSelectedBandIndex,
                            onDrag: { i, hz, gain in sound.setBandFrequencyAndGain(i, hz, gain) })
                        .frame(height: 200)
                        .listRowInsets(EdgeInsets(top: Spacing.sm, leading: Spacing.sm, bottom: Spacing.sm, trailing: Spacing.sm))
                } else {
                    Text(L("Eight fixed frequency bands with smooth, overlapping response."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.toolSectionAppearance()
            Section {
                Button { importingPresetPack = true } label: {
                    Label(L("Import preset pack"), systemImage: "square.and.arrow.down")
                }
                Button(action: exportPresetPack) label: {
                    Label(L("Export custom presets"), systemImage: "square.and.arrow.up")
                }
                .disabled(settings.customPresets.isEmpty)
                Text(L("Move your custom parametric and graphic EQ presets between SONORA installs."))
                    .font(.footnote).foregroundStyle(.secondary)
            } header: { Text(L("Preset packs")) }
            .toolSectionAppearance()
            .alert(L("EQ preset packs"), isPresented: $showsPresetPackMessage) {
                Button(L("OK"), role: .cancel) {}
            } message: {
                Text(presetPackMessage)
            }
            if settings.mode == .parametric {
                Section(L("Bands")) {
                    Stepper(L("Active bands: %d", settings.activeBandCount),
                            value: Binding(get: { settings.activeBandCount }, set: sound.setActiveBandCount),
                            in: Equalizer.minBandCount...Equalizer.bandCount)
                    Picker(L("Band"), selection: Binding(get: { selected }, set: sound.setSelectedBandIndex)) {
                        ForEach(0..<settings.activeBandCount, id: \.self) { Text("\($0 + 1)").tag($0) }
                    }.pickerStyle(.segmented)
                }.toolSectionAppearance().disabled(!settings.isEqEnabled)
                Section(L("Band %d", selected + 1)) {
                    let first = selected == 0, last = selected == settings.activeBandCount - 1
                    if first || last || band.filterType != .peaking {
                        let shelf: FilterType = band.filterType != .peaking ? band.filterType : (first ? .lowShelf : .highShelf)
                        Picker(L("Filter type"), selection: Binding(get: { band.filterType == shelf ? 1 : 0 },
                                                                      set: { sound.setFilterType(selected, $0 == 1 ? shelf : .peaking) })) {
                            Text(L("Bell")).tag(0); Text(L("Shelf")).tag(1)
                        }.pickerStyle(.segmented)
                    }
                    labeledSlider(L("Center frequency"), value: formatFrequency(band.frequencyHz),
                                  binding: Binding(get: { frequencyToNormalized(band.frequencyHz) },
                                                   set: { sound.setBandFrequency(selected, normalizedToFrequency($0)) }), range: 0...1)
                    labeledSlider(L("Gain"), value: formatGain(band.gainDb),
                                  binding: Binding(get: { band.gainDb }, set: { sound.setBandGain(selected, $0) }),
                                  range: Equalizer.minGainDb...Equalizer.maxGainDb)
                    labeledSlider(L("Q-factor (sharpness)"), value: String(format: "%.2f", band.q),
                                  binding: Binding(get: { band.q }, set: { sound.setBandQ(selected, $0) }),
                                  range: Equalizer.minQ...Equalizer.maxQ)
                }.toolSectionAppearance().disabled(!settings.isEqEnabled)
            } else {
                Section(L("Graphic bands")) {
                    ForEach(0..<Equalizer.bandCount, id: \.self) { i in
                        labeledSlider(formatFrequency(Equalizer.graphicFrequencies[i]), value: formatGain(settings.graphicGains[i]),
                                      binding: Binding(get: { settings.graphicGains[i] }, set: { sound.setGraphicBandGain(i, $0) }),
                                      range: Equalizer.minGainDb...Equalizer.maxGainDb)
                    }
                }.toolSectionAppearance().disabled(!settings.isEqEnabled)
            }
            Section(L("Bass & treble")) {
                labeledSlider(L("Bass"), value: formatGain(settings.bassDb),
                              binding: Binding(get: { settings.bassDb }, set: sound.setBassGain),
                              range: Equalizer.minToneDb...Equalizer.maxToneDb)
                labeledSlider(L("Treble"), value: formatGain(settings.trebleDb),
                              binding: Binding(get: { settings.trebleDb }, set: sound.setTrebleGain),
                              range: Equalizer.minToneDb...Equalizer.maxToneDb)
            }.toolSectionAppearance().disabled(!settings.isEqEnabled)
            Section(L("Automatic anti-clipping")) {
                LabeledContent(L("Preamp"), value: formatGain(sound.automaticPreampDb))
                Text(L("SONORA automatically lowers preamp gain to preserve headroom for combined EQ boosts."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.toolSectionAppearance()
        }
        .contentMargins(.bottom, router.presentedTool != nil ? AppNavigationMetrics.reservedHeight + Spacing.lg : Spacing.xxl, for: .scrollContent)
        .modifier(ToolPageAppearance()).tracksLibraryScrolling(usesUIKit: true)
        .navigationTitle(L("Equalizer"))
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
            let document = try EqualizerPresetPackDocument(configuration: .init(file: FileWrapper(regularFileWithContents: Data(contentsOf: url))))
            let count = sound.importCustomPresets(try document.pack.validatedPresets())
            guard count > 0 else { throw PresetPackError.invalidCount }
            showPresetPackMessage(L("Imported %d custom presets.", count))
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
