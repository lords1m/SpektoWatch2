import SwiftUI
import PhotosUI

// MARK: - Station theme picker

/// One tile per station theme: a small platform-wall specimen in the
/// theme's own colours, with its line badge and name. Drop into a Settings
/// `Section` as-is. The selected tile gets a 2pt ink outline.
struct FerriteThemePicker: View {
    private let columns = [GridItem(.adaptive(minimum: 140), spacing: FerriteSpace.m)]

    var body: some View {
        let store = FerriteThemeStore.shared
        LazyVGrid(columns: columns, spacing: FerriteSpace.m) {
            ForEach(FerriteTheme.allCases) { theme in
                let selected = store.theme == theme
                Button {
                    withAnimation(FerriteMotion.standard) { store.select(theme) }
                } label: {
                    FerriteThemeSwatch(theme: theme, isSelected: selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(theme.name), \(theme.line.label)")
                .accessibilityHint(theme.summary)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct FerriteThemeSwatch: View {
    let theme: FerriteTheme
    let isSelected: Bool

    var body: some View {
        let palette = theme.palette
        VStack(alignment: .leading, spacing: FerriteSpace.xs) {
            // Specimen: the theme's ground, a card, and a Kennfarbe bar.
            ZStack(alignment: .bottomLeading) {
                palette.background
                VStack(alignment: .leading, spacing: FerriteSpace.xs) {
                    HStack(spacing: FerriteSpace.xs) {
                        Rectangle().fill(palette.kennfarbe).frame(width: 8, height: 8)
                        Rectangle().fill(palette.labelSecondary).frame(width: 34, height: 3)
                    }
                    Rectangle().fill(palette.label).frame(width: 44, height: 8)
                    HStack(spacing: 2) {
                        ForEach(0..<8, id: \.self) { index in
                            Rectangle()
                                .fill(index < 5 ? palette.kennfarbe : palette.surfaceSunken)
                                .frame(width: 7, height: 10)
                        }
                    }
                }
                .padding(FerriteSpace.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface)
                .overlay(Rectangle().strokeBorder(palette.label, lineWidth: FerriteStroke.hairline))
                .padding(FerriteSpace.s)
            }
            .frame(height: 84)
            .overlay(Rectangle().strokeBorder(FerriteColor.hairline, lineWidth: FerriteStroke.hairline))
            .padding(FerriteSpace.xs)
            .overlay(Rectangle().strokeBorder(isSelected ? FerriteColor.label : .clear, lineWidth: FerriteStroke.line))

            HStack(spacing: FerriteSpace.xs) {
                FerriteLineBadge(line: theme.line)
                Text(theme.name)
                    .font(FerriteFont.footnote.weight(isSelected ? .bold : .semibold))
                    .foregroundStyle(FerriteColor.label)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, FerriteSpace.xs)
            Text(theme.summary)
                .font(FerriteFont.caption)
                .foregroundStyle(FerriteColor.labelSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, FerriteSpace.xs)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Background photo

/// Settings section for the background photo: pick, scrim, blur, remove.
struct FerriteBackgroundPhotoSection: View {
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        let store = FerriteBackgroundStore.shared
        Section {
            if let image = store.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 140)
                    .frame(maxWidth: .infinity)
                    .overlay(FerriteColor.background.opacity(store.veil))
                    .overlay(alignment: .bottomLeading) {
                        Text("Vorschau")
                            .font(FerriteFont.eyebrow)
                            .tracking(FerriteTracking.eyebrow)
                            .textCase(.uppercase)
                            .foregroundStyle(FerriteColor.label)
                            .padding(FerriteSpace.s)
                    }
                    .clipped()
                    .overlay(Rectangle().strokeBorder(FerriteColor.label, lineWidth: FerriteStroke.hairline))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Vorschau des Hintergrundbilds")
                    .listRowInsets(EdgeInsets(top: FerriteSpace.s, leading: FerriteSpace.l,
                                              bottom: FerriteSpace.s, trailing: FerriteSpace.l))
            }

            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label(store.hasPhoto ? "Anderes Foto wählen" : "Foto wählen", systemImage: "photo.on.rectangle")
            }
            .disabled(store.status == .loading)

            if store.status == .loading {
                HStack(spacing: FerriteSpace.s) {
                    ProgressView()
                    Text("Foto wird vorbereitet …")
                        .foregroundStyle(FerriteColor.labelSecondary)
                }
            }

            if case .failed(let message) = store.status {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(FerriteFont.footnote)
                    .foregroundStyle(FerriteColor.label)
            }

            if store.hasPhoto {
                VStack(alignment: .leading, spacing: FerriteSpace.xs) {
                    HStack {
                        Text("Schleier")
                        Spacer()
                        Text(store.veil, format: .percent.precision(.fractionLength(0)))
                            .font(FerriteFont.readout)
                            .foregroundStyle(FerriteColor.labelSecondary)
                    }
                    Slider(
                        value: Binding(get: { store.veil }, set: { store.setVeil($0) }),
                        in: FerriteBackgroundStore.veilRange
                    )
                    .accessibilityLabel("Schleier")
                    .accessibilityValue(Text(store.veil, format: .percent.precision(.fractionLength(0))))
                }
                Toggle("Weichzeichnen", isOn: Binding(get: { store.isBlurred }, set: { store.setBlurred($0) }))
                Button("Foto entfernen", role: .destructive) {
                    withAnimation(FerriteMotion.standard) { store.removePhoto() }
                }
            }
        } header: {
            Text("Hintergrundbild")
        } footer: {
            Text("Das Foto bleibt auf diesem Gerät. Der Schleier legt die Grundfarbe des Bahnhofs über das Bild, damit Text lesbar bleibt.")
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
    }

    private func load(_ item: PhotosPickerItem) async {
        let store = FerriteBackgroundStore.shared
        do {
            if let data = try await item.loadTransferable(type: Data.self) {
                await store.importPhoto(data: data)
            } else {
                store.reportFailure("Das Foto ist nicht verfügbar. Lade es zuerst in der Fotos-App herunter.")
            }
        } catch {
            store.reportFailure("Das Foto konnte nicht geladen werden. Wähle ein anderes Bild.")
        }
        pickerItem = nil
    }
}
