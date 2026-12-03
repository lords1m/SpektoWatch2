import SwiftUI
import UniformTypeIdentifiers

// MARK: - App icon

/// iOS-style app icon in Ferrite colours: an ink squircle with a white
/// SF Symbol and a line-colour bar along the bottom edge (like the line
/// colour on a station sign), label underneath.
struct HomeAppIcon: View {
    let widget: WidgetConfiguration
    let iconSize: CGFloat
    var showsLabel: Bool = true

    @Environment(AppServices.self) private var services

    /// iOS badges are counts only — the recordings count.
    private var badgeText: String? {
        guard widget.type == .recordings else { return nil }
        let count = services.recordingManager.recordings.count
        return count > 0 ? (count > 99 ? "99+" : "\(count)") : nil
    }

    /// Single-value icons are told apart by their metric (LAF, LAeq …).
    private var label: String {
        if widget.type == .singleValue {
            return widget.settings["metric"] ?? WidgetSettings.defaultSingleValueMetric
        }
        return widget.type.homeShortName
    }

    var body: some View {
        VStack(spacing: 5) {
            HomeIconGlyph(symbol: widget.type.sfSymbol, line: widget.type.homeIconLine, size: iconSize, vivid: true)
                .overlay(alignment: .topTrailing) {
                    if let badgeText {
                        Text(badgeText)
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(FerriteLine.u2.onColor)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(Capsule().fill(FerriteStatus.recording))
                            .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                            .offset(x: 8, y: -8)
                            .accessibilityHidden(true)
                    }
                }
            if showsLabel {
                Text(label)
                    .font(FerriteFont.caption.weight(.medium))
                    .foregroundStyle(FerriteColor.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: iconSize + 20)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(widget.type == .singleValue ? "\(widget.type.rawValue) \(label)" : widget.type.rawValue)
        .accessibilityValue(badgeText.map { "\($0) Aufnahmen" } ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("featureIconTile-\(widget.type.rawValue)")
    }
}

/// The squircle itself, shared by Home icons and the dock.
///
/// `vivid` (Home Screen feature icons): a lit gradient of the feature's line
/// colour with a white glyph, like a modern iOS app icon. Otherwise the
/// Ferrite ink tile with the line colour as a bottom bar (dock).
struct HomeIconGlyph: View {
    let symbol: String
    var line: FerriteLine? = nil
    let size: CGFloat
    var symbolColor: Color = FerriteColor.onAccent
    var vivid: Bool = false

    private var vividBase: Color { line?.color ?? Color(.systemGray) }
    private var vividGlyph: Color { line == .u4 ? Color.black.opacity(0.78) : .white }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FerriteRadius.homeIcon(size), style: .continuous)
        Group {
            if vivid {
                shape
                    .fill(vividBase.gradient)
                    // Lift the top edge so the tile reads lit from above.
                    .overlay {
                        shape.fill(LinearGradient(colors: [.white.opacity(0.28), .clear],
                                                  startPoint: .top, endPoint: .center))
                    }
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.44, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(vividGlyph)
                            .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                    }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
            } else {
                shape
                    .fill(FerriteColor.label)
                    .overlay(alignment: .bottom) {
                        if let line {
                            Rectangle()
                                .fill(line.color)
                                .frame(height: max(5, (size * 0.11).rounded()))
                        }
                    }
                    // Sheen sits on the ink, under the symbol: the icon reads as a
                    // lit, slightly domed tile rather than a flat stamp.
                    .overlay { FerriteSheen(shape: shape, color: FerriteDepth.iconSheen) }
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(symbolColor)
                            .offset(y: line == nil ? 0 : -size * 0.04)
                    }
                    .clipShape(shape)
                    // Ink edge keeps the icon readable on a black wallpaper in dark mode.
                    .overlay(shape.strokeBorder(FerriteColor.hairline, lineWidth: FerriteStroke.hairline))
            }
        }
        .ferriteDepth(in: shape)
        .frame(width: size, height: size)
    }
}

/// iOS press feel for icons: shrink and dim while held.
struct HomeIconPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Tile (icon or widget)

struct HomeScreenTileView: View {
    let widget: WidgetConfiguration
    /// Cells the tile occupies right now (the live preview while resizing).
    let span: HomeSpan
    let size: CGSize
    let metrics: HomeGridMetrics
    let isEditMode: Bool
    /// Columns from the tile's column to the right page edge: the widest it
    /// can grow by dragging without moving.
    let maxResizeColumns: Int
    let audioEngine: AudioEngine
    var fftConfig: FFTConfiguration
    let zoomNamespace: Namespace.ID

    var onLaunch: (WidgetConfiguration) -> Void
    var onDelete: (WidgetConfiguration) -> Void
    var onResize: (HomeSpan) -> Void
    /// Live span while an edge is dragged; `nil` when the drag ends.
    var onResizePreview: (HomeSpan?) -> Void
    var onUpdateSettings: ([String: String]) -> Void
    var onUpdateStyle: (WidgetDisplayStyle) -> Void
    var onEnterEditMode: () -> Void

    @State private var showSettings = false
    @State private var resizeStart: HomeSpan?
    @State private var resizeTarget: HomeSpan?
    /// Card size at the moment the drag began.
    @State private var resizeStartSize: CGSize?
    /// Size the card is drawn at while an edge is dragged: follows the
    /// finger continuously (rubber-banding past the limits); the grid
    /// re-flows around the snapped target underneath.
    @State private var liveSize: CGSize?
    /// True while a grip is touched. Resets on its own when the system
    /// cancels the gesture (where `onEnded` never fires).
    @GestureState private var gripActive = false

    private var isIcon: Bool { widget.isHomeIcon }
    private var isResizing: Bool { resizeTarget != nil }
    /// What the card is drawn at: the finger-following size while
    /// resizing, the grid frame otherwise.
    private var displaySize: CGSize { liveSize ?? size }

    /// Stable per-tile phase so tiles jiggle out of sync (UUID byte sum,
    /// not the per-launch-salted hashValue).
    private var jigglePhase: Double {
        let b = widget.id.uuid
        let sum = [b.0, b.1, b.2, b.3, b.4, b.5, b.6, b.7].reduce(0) { $0 &+ Int($1) }
        return Double(sum % 100) / 100
    }

    private var canResize: Bool {
        guard !isIcon else { return false }
        let range = WidgetConfiguration.homeSpanRange(for: widget.type)
        return range.min != range.max
    }

    var body: some View {
        content
            .overlay {
                if isEditMode && canResize { resizeHandles }
            }
            .overlay {
                if let resizeTarget { resizeBadge(resizeTarget) }
            }
            .overlay(alignment: .topLeading) {
                if isEditMode && !isResizing { removeBadge }
            }
            .frame(width: displaySize.width, height: displaySize.height)
            // Anchored top-leading in the grid cell: the card grows to the
            // right and down, under the finger, and may overhang the cell
            // while the drag is in progress.
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(alignment: .topLeading) {
                if isResizing { snapPlaceholder }
            }
            // Hold still while an edge is dragged, so the grip stays under the finger.
            .editJiggle(active: isEditMode && !isResizing, phase: jigglePhase, amplitude: isIcon ? 1.6 : 0.7)
            .onChange(of: gripActive) { _, active in
                // Cancelled gesture: `onEnded` is skipped, so finish here.
                if !active { finishResize() }
            }
            .onChange(of: isEditMode) { _, editing in
                // A drag cut short (Done tapped, app backgrounded) must not
                // leave the card stuck at its finger-following size.
                guard !editing, resizeStartSize != nil || liveSize != nil else { return }
                resizeStart = nil
                resizeTarget = nil
                resizeStartSize = nil
                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { liveSize = nil }
            }
            .contextMenu {
                if !isEditMode { menu }
            } preview: {
                preview
            }
            .sheet(isPresented: $showSettings) {
                WidgetSettingsView(
                    widget: widget,
                    onSave: onUpdateSettings,
                    onSaveWithStyle: { newSettings, newStyle in
                        onUpdateSettings(newSettings)
                        if newStyle != widget.displayStyle { onUpdateStyle(newStyle) }
                    }
                )
            }
    }

    @ViewBuilder
    private var content: some View {
        if isIcon {
            Button {
                guard !isEditMode else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onLaunch(widget)
            } label: {
                HomeAppIcon(widget: widget, iconSize: metrics.iconSize)
                    .matchedTransitionSource(id: widget.id, in: zoomNamespace)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HomeIconPressStyle())
        } else {
            WidgetCardView(
                widget: widget,
                audioEngine: audioEngine,
                fftConfig: fftConfig,
                isEditMode: isEditMode,
                onDelete: { onDelete(widget) },
                onResize: { _ in },
                onUpdateSettings: onUpdateSettings,
                onUpdateStyle: onUpdateStyle,
                onLaunchFeature: { _ in onLaunch(widget) },
                chrome: .homeWidget,
                heightOverride: displaySize.height
            )
            .equatable()
            // Widgets lay out by span (`\.homeSpan` / `\.homeWidgetLayoutClass`):
            // the snapped target while an edge is dragged, the placed span otherwise.
            .environment(\.homeSpan, resizeTarget ?? span)
            // Fixed-size tile: cap Dynamic Type where text still fits.
            .dynamicTypeSize(...HomeWidgetTypography.maximumDynamicTypeSize)
            .frame(width: displaySize.width, height: displaySize.height)
            // In jiggle mode a tap edits the widget, like iOS; the live
            // content underneath stops taking touches.
            .overlay {
                if isEditMode {
                    Color.clear
                        .contentShape(RoundedRectangle(cornerRadius: FerriteRadius.homeWidget, style: .continuous))
                        .onTapGesture { showSettings = true }
                        .accessibilityLabel("\(widget.type.rawValue) bearbeiten")
                        .accessibilityAddTraits(.isButton)
                }
            }
        }
    }

    private var removeBadge: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { onDelete(widget) }
        } label: {
            Image(systemName: "minus")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(FerriteColor.label)
                .frame(width: 24, height: 24)
                .background(Circle().fill(FerriteGlass.fillStrong))
                .overlay(Circle().strokeBorder(FerriteColor.label, lineWidth: FerriteStroke.hairline))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: isIcon ? (size.width - metrics.iconSize) / 2 - 20 : -20, y: -20)
        .transition(.scale.combined(with: .opacity))
        .accessibilityIdentifier("widgetDeleteButton")
        .accessibilityLabel("\(widget.type.rawValue) entfernen")
    }

    // MARK: Drag-resize

    private enum ResizeEdge { case trailing, bottom, corner }

    /// Thickness of the touch strip along a draggable edge; half of it
    /// lies outside the card so the edge itself is easy to grab.
    private static let edgeStrip: CGFloat = 32

    /// The whole right edge, the whole bottom edge and the bottom-right
    /// corner are grab zones. The card follows the finger; the page
    /// re-flows around the nearest whole-cell size, which the card springs
    /// to when the finger lifts.
    private var resizeHandles: some View {
        let strip = Self.edgeStrip
        return ZStack(alignment: .topLeading) {
            resizeGrip(.trailing)
                .frame(width: strip, height: max(0, displaySize.height - strip))
                .offset(x: displaySize.width - strip / 2, y: 0)
            resizeGrip(.bottom)
                .frame(width: max(0, displaySize.width - strip), height: strip)
                .offset(x: 0, y: displaySize.height - strip / 2)
            resizeGrip(.corner)
                .frame(width: 44, height: 44)
                .offset(x: displaySize.width - 26, y: displaySize.height - 26)
        }
        .frame(width: displaySize.width, height: displaySize.height, alignment: .topLeading)
        .transition(.opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Größe von \(widget.type.rawValue)")
        .accessibilityValue("\(span.columns) Spalten, \(span.rows) Zeilen")
        .accessibilityIdentifier("homeResizeHandle")
        .accessibilityAction(named: "Breiter") { step(columns: 1, rows: 0) }
        .accessibilityAction(named: "Schmaler") { step(columns: -1, rows: 0) }
        .accessibilityAction(named: "Höher") { step(columns: 0, rows: 1) }
        .accessibilityAction(named: "Niedriger") { step(columns: 0, rows: -1) }
    }

    private func resizeGrip(_ edge: ResizeEdge) -> some View {
        let active = isResizing
        return ZStack {
            Color.clear
            switch edge {
            case .trailing:
                gripPill(width: 5, height: active ? 44 : 32)
            case .bottom:
                gripPill(width: active ? 44 : 32, height: 5)
            case .corner:
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(FerriteColor.label)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(FerriteGlass.fillStrong))
                    .overlay(Circle().strokeBorder(FerriteColor.label, lineWidth: FerriteStroke.hairline))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                    .scaleEffect(active ? 1.12 : 1)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: active)
        .contentShape(Rectangle())
        // Beats the reorder drag and the page scroll: dragging an edge
        // resizes. A few points of slop keep a plain tap near the edge
        // opening the widget's settings as before.
        .highPriorityGesture(resizeGesture(edge))
    }

    private func gripPill(width: CGFloat, height: CGFloat) -> some View {
        Capsule()
            .fill(FerriteColor.label)
            .frame(width: width, height: height)
            .overlay(Capsule().strokeBorder(FerriteColor.background, lineWidth: FerriteStroke.hairline))
            .shadow(color: .black.opacity(0.18), radius: 2, y: 0.5)
    }

    private func cardWidth(columns: Int) -> CGFloat {
        CGFloat(columns - 1) * metrics.pitch + metrics.iconSize
    }

    private func cardHeight(rows: Int) -> CGFloat {
        CGFloat(rows - 1) * metrics.pitch + metrics.iconSize
    }

    /// iOS-like resistance past a limit: the card keeps moving with the
    /// finger, but less and less.
    private func rubberBand(_ value: CGFloat, min lo: CGFloat, max hi: CGFloat) -> CGFloat {
        if value > hi { return hi + pow(value - hi, 0.7) }
        if value < lo { return max(lo * 0.85, lo - pow(lo - value, 0.7)) }
        return value
    }

    private func resizeGesture(_ edge: ResizeEdge) -> some Gesture {
        DragGesture(minimumDistance: edge == .corner ? 0 : 3, coordinateSpace: .global)
            .updating($gripActive) { _, active, _ in active = true }
            .onChanged { value in
                let start: HomeSpan
                let startSize: CGSize
                if let resizeStart, let resizeStartSize {
                    start = resizeStart
                    startSize = resizeStartSize
                } else {
                    start = span
                    startSize = size
                    resizeStart = span
                    resizeStartSize = size
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                let lo = constrained(.single)
                let hi = constrained(HomeSpan(columns: HomeGridMetrics.columns, rows: HomeGridMetrics.maxRows))

                // Raw size under the finger, then the nearest whole span.
                let rawWidth = edge == .bottom ? startSize.width : startSize.width + value.translation.width
                let rawHeight = edge == .trailing ? startSize.height : startSize.height + value.translation.height
                let columns = edge == .bottom ? start.columns
                    : Int(((rawWidth - metrics.iconSize) / metrics.pitch).rounded()) + 1
                let rows = edge == .trailing ? start.rows
                    : Int(((rawHeight - metrics.iconSize) / metrics.pitch).rounded()) + 1
                let target = constrained(HomeSpan(columns: columns, rows: rows))

                var live = Transaction()
                live.disablesAnimations = true
                withTransaction(live) {
                    liveSize = CGSize(
                        width: rubberBand(rawWidth, min: cardWidth(columns: lo.columns), max: cardWidth(columns: hi.columns)),
                        height: rubberBand(rawHeight, min: cardHeight(rows: lo.rows), max: cardHeight(rows: hi.rows))
                    )
                }

                guard target != resizeTarget else { return }
                if resizeTarget != nil { UISelectionFeedbackGenerator().selectionChanged() }
                resizeTarget = target
                onResizePreview(target)
            }
            .onEnded { _ in finishResize() }
    }

    /// Lifts the finger (or the system cancelled the drag): commit the
    /// snapped span and settle the card onto its cells.
    private func finishResize() {
        guard resizeStartSize != nil || liveSize != nil else { return }
        let start = resizeStart
        let target = resizeTarget
        resizeStart = nil
        resizeTarget = nil
        resizeStartSize = nil
        if let target, target != start {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        // One spring for all of it: the card settles from under the
        // finger onto its cells while the page finishes re-flowing.
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            liveSize = nil
            if let target, target != start { onResize(target) }
            onResizePreview(nil)
        }
    }

    /// Where the card will land: a soft frosted slot at the snapped size.
    private var snapPlaceholder: some View {
        let shape = RoundedRectangle(
            cornerRadius: size.height < 100 ? FerriteRadius.homeIcon(size.height) : FerriteRadius.homeWidget,
            style: .continuous)
        return shape
            .fill(Color.white.opacity(0.16))
            .overlay(shape.strokeBorder(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
            .frame(width: size.width, height: size.height)
            .transition(.opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Per-type limits, and no wider than the room to the right page edge.
    private func constrained(_ raw: HomeSpan) -> HomeSpan {
        var result = WidgetConfiguration.normalizedHomeSpan(raw, for: widget.type, settings: widget.settings)
        let minColumns = WidgetConfiguration.homeSpanRange(for: widget.type).min.columns
        result.columns = min(result.columns, max(maxResizeColumns, minColumns))
        return result
    }

    /// VoiceOver resize: one cell per action.
    private func step(columns dc: Int, rows dr: Int) {
        let target = constrained(HomeSpan(columns: span.columns + dc, rows: span.rows + dr))
        guard target != span else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { onResize(target) }
    }

    private func resizeBadge(_ target: HomeSpan) -> some View {
        Text(target.label)
            .font(FerriteFont.headline.monospacedDigit())
            .foregroundStyle(FerriteColor.label)
            .padding(.horizontal, FerriteSpace.m)
            .frame(height: 30)
            .ferriteGlass()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Context menu

    @ViewBuilder
    private var menu: some View {
        Button {
            onEnterEditMode()
        } label: {
            Label("Home-Bildschirm bearbeiten", systemImage: "apps.iphone")
        }

        if isIcon {
            Button {
                onLaunch(widget)
            } label: {
                Label("Öffnen", systemImage: "arrow.up.forward.app")
            }
            Button {
                onUpdateStyle(.liveWidget)
            } label: {
                Label("Als Widget anzeigen", systemImage: "square.grid.2x2")
            }
        } else {
            Button {
                showSettings = true
            } label: {
                Label("Widget bearbeiten", systemImage: "info.circle")
            }
            let spans = widget.availableHomeSpans
            if spans.count > 1 {
                Menu {
                    ForEach(spans, id: \.self) { option in
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { onResize(option) }
                        } label: {
                            let title = option.familyName.map { "\($0) (\(option.label))" } ?? option.label
                            if option == span {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                } label: {
                    Label("Größe", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            }
            Button {
                onUpdateStyle(.icon)
            } label: {
                Label("Als Icon anzeigen", systemImage: "app")
            }
        }

        Divider()

        Button(role: .destructive) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { onDelete(widget) }
        } label: {
            Label(isIcon ? "Vom Home-Bildschirm entfernen" : "Widget entfernen",
                  systemImage: "minus.circle")
        }
    }

    /// Lightweight lift preview: never re-mounts the live kernel (Metal,
    /// 15 Hz subscriptions) just to show the context-menu snapshot.
    @ViewBuilder
    private var preview: some View {
        if isIcon {
            HomeIconGlyph(symbol: widget.type.sfSymbol, line: widget.type.homeIconLine, size: metrics.iconSize * 1.25, vivid: true)
        } else {
            let shape = RoundedRectangle(cornerRadius: FerriteRadius.homeWidget, style: .continuous)
            VStack(spacing: FerriteSpace.s) {
                Image(systemName: widget.type.sfSymbol)
                    .font(.system(size: 28, weight: .semibold))
                Text(widget.type.rawValue)
                    .font(FerriteFont.headline)
                FerriteStatusBadge(state: .live)
            }
            .foregroundStyle(FerriteColor.label)
            .frame(width: max(size.width, 160), height: min(max(size.height, 120), 360))
            .background(FerriteColor.surface, in: shape)
            .overlay(shape.strokeBorder(FerriteColor.label, lineWidth: FerriteStroke.hairline))
        }
    }
}

// MARK: - Page

/// One Home Screen page: tiled-wall wallpaper and tiles, packed into a grid
/// whose column count responds to the vertical size class.
struct HomeScreenPage: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    let widgets: [WidgetConfiguration]
    let isEditMode: Bool
    let isActive: Bool
    let audioEngine: AudioEngine
    let fftConfig: FFTConfiguration
    let zoomNamespace: Namespace.ID
    @Binding var reorderItems: [WidgetConfiguration]
    @Binding var draggedWidget: WidgetConfiguration?

    var onLaunch: (WidgetConfiguration) -> Void
    var onDelete: (WidgetConfiguration) -> Void
    var onResize: (UUID, HomeSpan) -> Void
    var onUpdateSettings: (UUID, [String: String]) -> Void
    var onUpdateStyle: (UUID, WidgetDisplayStyle) -> Void
    var onSetEditMode: (Bool) -> Void
    var onSaveOrder: () -> Void

    @State private var dropTargetID: UUID?
    /// Span of the widget whose edge is being dragged; the grid re-flows
    /// around it live and the span is saved when the finger lifts.
    @State private var resizePreview: ResizePreview?

    private struct ResizePreview: Equatable {
        let id: UUID
        let span: HomeSpan
    }

    private func span(of widget: WidgetConfiguration) -> HomeSpan {
        if let resizePreview, resizePreview.id == widget.id { return resizePreview.span }
        return widget.resolvedHomeSpan
    }

    var body: some View {
        GeometryReader { geo in
            let columns = verticalSizeClass == .compact
                ? HomeGridMetrics.landscapeColumns
                : HomeGridMetrics.columns
            let metrics = HomeGridMetrics(width: geo.size.width, columns: columns)
            let packed = HomeGridPacker.pack(
                widgets.map { ($0.id, span(of: $0)) },
                columns: metrics.gridColumns
            )

            ScrollView(.vertical) {
                // One sampling region for all glass cards; spacing 0 keeps neighbours from merging.
                FerriteGlassGroup(spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        // Empty wallpaper: long-press enters jiggle mode, a tap
                        // leaves it — the same as on iOS.
                        Color.clear
                            .frame(width: geo.size.width)
                            .frame(minHeight: max(metrics.height(rows: packed.rows), geo.size.height - 24))
                            .contentShape(Rectangle())
                            .onTapGesture { if isEditMode { onSetEditMode(false) } }
                            .onLongPressGesture(minimumDuration: 0.5) {
                                guard !isEditMode else { return }
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                onSetEditMode(true)
                            }

                        if widgets.isEmpty {
                            emptyState
                                .frame(width: geo.size.width)
                                .padding(.top, metrics.pitch)
                        }

                        ForEach(widgets) { widget in
                            if let placement = packed.placements[widget.id] {
                                let frame = metrics.frame(column: placement.column, row: placement.row,
                                                          span: placement.span, isIcon: widget.isHomeIcon)
                                tile(widget, placement: placement, frame: frame, metrics: metrics)
                                    .zIndex(resizePreview?.id == widget.id ? 1 : 0)
                            }
                        }
                    }
                }
                .padding(.top, FerriteSpace.m)
                .padding(.bottom, FerriteSpace.xl)
                .animation(.spring(response: 0.38, dampingFraction: 0.82), value: widgets.map(\.id))
                .animation(.spring(response: 0.38, dampingFraction: 0.82), value: widgets.map(\.resolvedHomeSpan))
                .animation(.interactiveSpring(response: 0.28, dampingFraction: 0.86), value: resizePreview)
            }
            .scrollDisabled(resizePreview != nil)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .onChange(of: isEditMode) { _, editing in
            if !editing { resizePreview = nil }
        }
    }

    @ViewBuilder
    private func tile(_ widget: WidgetConfiguration, placement: HomeGridPacker.Placement, frame: CGRect, metrics: HomeGridMetrics) -> some View {
        let view = HomeScreenTileView(
            widget: widget,
            span: placement.span,
            size: frame.size,
            metrics: metrics,
            isEditMode: isEditMode,
            maxResizeColumns: min(HomeGridMetrics.columns, metrics.gridColumns - placement.column),
            audioEngine: audioEngine,
            fftConfig: fftConfig,
            zoomNamespace: zoomNamespace,
            onLaunch: onLaunch,
            onDelete: onDelete,
            onResize: { onResize(widget.id, $0) },
            onResizePreview: { span in
                resizePreview = span.map { ResizePreview(id: widget.id, span: $0) }
            },
            onUpdateSettings: { onUpdateSettings(widget.id, $0) },
            onUpdateStyle: { onUpdateStyle(widget.id, $0) },
            onEnterEditMode: { onSetEditMode(true) }
        )
        .frame(width: frame.width, height: frame.height)
        // Scale, not opacity: partial opacity on an ancestor flattens the glass.
        .scaleEffect(dropTargetID == widget.id && draggedWidget?.id != widget.id ? 0.94 : 1)
        .offset(x: frame.minX, y: frame.minY)

        if isEditMode && isActive {
            view
                .onDrag {
                    draggedWidget = widget
                    return NSItemProvider(object: widget.id.uuidString as NSString)
                } preview: {
                    if widget.isHomeIcon {
                        HomeIconGlyph(symbol: widget.type.sfSymbol, line: widget.type.homeIconLine, size: metrics.iconSize, vivid: true)
                    } else {
                        RoundedRectangle(cornerRadius: FerriteRadius.homeWidget, style: .continuous)
                            .fill(FerriteColor.surface)
                            .overlay(Image(systemName: widget.type.sfSymbol).font(.title))
                            .frame(width: frame.width * 0.6, height: frame.height * 0.6)
                    }
                }
                .onDrop(of: [UTType.text], delegate: WidgetDropDelegate(
                    item: widget,
                    items: $reorderItems,
                    draggedItem: $draggedWidget,
                    dropTargetWidgetID: $dropTargetID,
                    isEnabled: true,
                    onSave: onSaveOrder
                ))
        } else {
            view
        }
    }

    private var emptyState: some View {
        VStack(spacing: FerriteSpace.s) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 36, weight: .regular))
            Text(isEditMode ? "Tippe auf +, um ein Widget hinzuzufügen." : "Lange drücken, um den Home-Bildschirm zu bearbeiten.")
                .font(FerriteFont.callout)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(FerriteColor.labelSecondary)
        .padding(.horizontal, FerriteSpace.xxl)
        .allowsHitTesting(false)
    }
}

// MARK: - Wallpaper

/// Home wallpaper: a soft colour field the glass widgets can refract
/// (see `HomeMeshWallpaper`).
struct HomeWallpaper: View {
    var body: some View {
        HomeMeshWallpaper()
    }
}

// MARK: - Page indicator

/// iOS page dots in a small glass capsule, with the instrument status on
/// the left (where iOS 26 shows its search pill).
struct HomePageIndicator<Status: View>: View {
    let count: Int
    let current: Int
    var onSelect: (Int) -> Void
    @ViewBuilder var status: Status

    var body: some View {
        HStack(spacing: FerriteSpace.m) {
            status
            if count > 1 {
                Rectangle()
                    .fill(FerriteColor.separator)
                    .frame(width: FerriteStroke.hairline, height: 14)
                HStack(spacing: 8) {
                    ForEach(0..<count, id: \.self) { index in
                        Circle()
                            .fill(index == current ? FerriteColor.label : FerriteColor.labelTertiary.opacity(0.45))
                            .frame(width: 7, height: 7)
                            .contentShape(Rectangle().inset(by: -6))
                            .onTapGesture { onSelect(index) }
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Seite \(current + 1) von \(count)")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: if current + 1 < count { onSelect(current + 1) }
                    case .decrement: if current > 0 { onSelect(current - 1) }
                    @unknown default: break
                    }
                }
            }
        }
        .padding(.horizontal, FerriteSpace.m)
        .frame(height: 30)
        .ferriteGlass()
    }
}

// MARK: - Edit bar

/// Jiggle-mode top bar: "+" to add a widget on the left, page management
/// and "Fertig" on the right — the iOS Home Screen edit layout.
struct HomeEditBar: View {
    var onAdd: () -> Void
    var onPages: () -> Void
    var onDone: () -> Void

    var body: some View {
        // One glass group: the three buttons appear together and share the
        // same material. Spacing below the 8pt gap keeps them separate.
        FerriteGlassGroup(spacing: FerriteSpace.xs) {
            buttons
        }
        .padding(.horizontal, FerriteSpace.l)
        .padding(.top, FerriteSpace.xs)
    }

    private var buttons: some View {
        HStack(spacing: FerriteSpace.s) {
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .bold))
                    .accessibilityIdentifier("addWidgetButton")
                    .accessibilityLabel("Widget hinzufügen")
            }
            .buttonStyle(.ferriteGlassRound)

            Spacer(minLength: FerriteSpace.s)

            // At accessibility text sizes the labels no longer fit on one line
            // (they wrapped letter by letter); fall back to icon-only glass
            // buttons. VoiceOver labels and test identifiers stay the same, and
            // the large content viewer shows the label on long press.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FerriteSpace.s) {
                    pagesButton(iconOnly: false)
                    doneButton(iconOnly: false)
                }
                HStack(spacing: FerriteSpace.s) {
                    pagesButton(iconOnly: true)
                    doneButton(iconOnly: true)
                }
            }
        }
    }

    @ViewBuilder
    private func pagesButton(iconOnly: Bool) -> some View {
        if iconOnly {
            Button(action: onPages) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 17, weight: .bold))
                    .accessibilityIdentifier("layoutsButton")
                    .accessibilityLabel("Seiten")
            }
            .buttonStyle(.ferriteGlassRound)
            .accessibilityShowsLargeContentViewer {
                Label("Seiten", systemImage: "square.stack.3d.up")
            }
        } else {
            Button(action: onPages) {
                Label("Seiten", systemImage: "square.stack.3d.up")
                    .font(FerriteFont.headline)
                    .lineLimit(1)
                    .accessibilityIdentifier("layoutsButton")
            }
            .buttonStyle(.ferriteGlass)
        }
    }

    @ViewBuilder
    private func doneButton(iconOnly: Bool) -> some View {
        if iconOnly {
            Button(action: onDone) {
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .bold))
                    .accessibilityIdentifier("editDashboardButton")
                    .accessibilityLabel("Bearbeiten beenden")
            }
            .buttonStyle(.ferriteGlassProminent)
            .accessibilityShowsLargeContentViewer {
                Label("Fertig", systemImage: "checkmark")
            }
        } else {
            Button(action: onDone) {
                Text("Fertig")
                    .font(FerriteFont.headline)
                    .lineLimit(1)
                    .padding(.horizontal, FerriteSpace.xs)
                    .accessibilityIdentifier("editDashboardButton")
                    .accessibilityLabel("Bearbeiten beenden")
            }
            .buttonStyle(.ferriteGlassProminent)
        }
    }
}
