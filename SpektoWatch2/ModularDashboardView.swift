import SwiftUI
import UniformTypeIdentifiers

/// The app's main screen, laid out and behaving like the iOS Home Screen:
/// swipeable pages (one per preset) of icons and widgets on the tiled
/// wallpaper, page dots with the instrument status, and a glass dock with
/// the transport controls. Long-press enters jiggle mode.
struct ModularDashboardView: View {
    @State private var viewModel: DashboardViewModel
    @Bindable private var dashboardManager: DashboardManager
    @Environment(AppServices.self) private var services
    @State private var showLayoutsSheet = false
    @State private var launchedFeature: FeatureLauncherDestination?
    @State private var recordingFeedbackMessage: String?
    @AppStorage("dashboard.activePreset") private var activePresetID: String = "overview"
    @Namespace private var zoomNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The page the pager shows. Owned locally so a swipe never waits on
    /// `DashboardManager` (widget swap, persistence, observation fan-out);
    /// the manager follows once the page has settled.
    @State private var pageSelection: Int
    /// Centre of the window of live (mounted) pages. Follows `pageSelection`
    /// only once a swipe has settled: the paged TabView flips its selection
    /// at the swipe's halfway point, and mounting/unmounting pages there
    /// (widgets, Metal drawables) stalled the swipe mid-flight.
    @State private var mountedCenter: Int
    @State private var pageCommitTask: Task<Void, Never>?

    /// `dashboardManager` is owned by the caller (ContentView's @State).
    init(audioEngine: AudioEngine, connectivityManager: WatchConnectivityManager, dashboardManager: DashboardManager) {
        _viewModel = State(initialValue: DashboardViewModel(dashboardManager: dashboardManager, audioEngine: audioEngine, connectivityManager: connectivityManager))
        self.dashboardManager = dashboardManager
        _pageSelection = State(initialValue: dashboardManager.activePresetIndex)
        _mountedCenter = State(initialValue: dashboardManager.activePresetIndex)
    }

    var body: some View {
        DesignTokensReader { _ in
            Group {
#if DEBUG
            if let galleryType = HomeWidgetGalleryLaunch.type {
                HomeWidgetSizeGallery(
                    type: galleryType,
                    rows: HomeWidgetGalleryLaunch.rows,
                    settings: HomeWidgetGalleryLaunch.settings,
                    audioEngine: viewModel.audioEngine,
                    fftConfig: services.fftConfiguration
                )
            } else {
                mainBody
            }
#else
            mainBody
#endif
            }
        }
    }

    private var isEditMode: Bool { dashboardManager.isEditMode }

    private func setEditMode(_ value: Bool) {
        guard dashboardManager.isEditMode != value else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
            dashboardManager.isEditMode = value
        }
    }

    private var mainBody: some View {
        ZStack {
            HomeWallpaper()

            dashboardContent

            if let toast = viewModel.widgetUndoToast {
                VStack {
                    Spacer()
                    widgetUndoSnackbar(toast)
                        .padding(.bottom, 12)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(10)
            }
        }
        // Plain safeAreaInset, not ferriteBar: on iOS 26 safeAreaBar leaves this
        // conditionally inserted bar horizontally offset after an exit/re-enter
        // cycle, and the paged home doesn't scroll, so there is no edge effect
        // to gain.
        .safeAreaInset(edge: .top, spacing: 0) {
            if isEditMode {
                HomeEditBar(
                    onAdd: viewModel.addWidget,
                    onPages: { showLayoutsSheet = true },
                    onDone: { setEditMode(false) }
                )
                // Reduce Motion: fade only, no slide.
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            } else if !MicrophoneAccess.isBypassed {
                // First-run setup; renders nothing once done or hidden.
                SetupChecklistCard(onOpenSettings: { viewModel.showSettings = true })
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .ferriteBar(edge: .bottom) {
            homeBottom
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.widgetUndoToast?.id)
        .onChange(of: dashboardManager.activePresetIndex) { _, newIndex in
            // External navigation (Layouts sheet, load finished): follow it.
            if pageSelection != newIndex {
                mountedCenter = newIndex
                pageSelection = newIndex
            }
            syncActivePresetStorage()
        }
        .onChange(of: pageSelection) { _, newIndex in
            commitPageSelection(newIndex)
        }
        .onChange(of: dashboardManager.navigation) { _, _ in
            syncActivePresetStorage()
        }
        .onAppear { syncActivePresetStorage() }
        .sheet(isPresented: $viewModel.showWidgetPicker) {
            WidgetPickerView(dashboardManager: viewModel.dashboardManager)
                .polishedSheetChrome()
        }
        .sheet(isPresented: $showLayoutsSheet) {
            LayoutsManagementView(dashboardManager: dashboardManager)
        }
        .sheet(isPresented: $viewModel.showSettings) {
            SettingsRootView(
                selectedMicrophoneSource: $viewModel.selectedMicrophoneSource,
                watchGain: $viewModel.watchGain,
                audioEngine: viewModel.audioEngine
            )
            .environment(services)
            .polishedSheetChrome()
        }
        .fullScreenCover(item: $launchedFeature) { destination in
            FeatureFullScreenHostView(
                destination: destination,
                audioEngine: viewModel.audioEngine,
                fftConfig: services.fftConfiguration,
                selectedMicrophoneSource: $viewModel.selectedMicrophoneSource,
                watchGain: $viewModel.watchGain
            )
            .environment(services)
            // App-open feel: the feature zooms out of its icon.
            .navigationTransition(.zoom(sourceID: destination.widget.id, in: zoomNamespace))
        }
        .onChange(of: viewModel.selectedMicrophoneSource) { _, newSource in
            viewModel.handleMicrophoneSourceChange(newSource)
        }
        .alert("Apple Watch nicht erreichbar", isPresented: $viewModel.showWatchNotReachableAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Stelle sicher, dass die Watch-App geöffnet ist und Bluetooth aktiv ist.")
        }
        .onChange(of: viewModel.watchGain) { _, newValue in
            viewModel.updateWatchGain(newValue)
        }
        .task {
            dashboardManager.startLoading()
            if UITestLaunchFlags.installWidgetSizeScreenshotPreset {
                await PersistenceMigrator.migrationsCompleted()
                dashboardManager.installWidgetSizeScreenshotPreset()
            }
        }
    }

    // MARK: Pages

    @ViewBuilder
    private var dashboardContent: some View {
        if dashboardManager.isCustomMode {
            page(widgets: dashboardManager.widgets, isActive: true)
        } else {
            TabView(selection: $pageSelection) {
                ForEach(Array(PresetCatalogue.all.indices), id: \.self) { index in
                    Group {
                        // Paged TabView mounts all pages eagerly. Only the
                        // active page and its swipe neighbors get a live
                        // page — otherwise every off-screen preset's widgets
                        // stay subscribed and re-render on each 15 Hz audio
                        // publish. Far pages mount on demand.
                        // Keyed on `mountedCenter` (moved once a swipe has
                        // settled), never on the mid-swipe selection; the
                        // selected page is always live so a fast double
                        // swipe can't land on an empty page.
                        if abs(index - mountedCenter) <= 1 || index == pageSelection {
                            page(
                                widgets: dashboardManager.widgets(forPresetIndex: index),
                                isActive: index == dashboardManager.activePresetIndex && index == pageSelection
                            )
                        } else {
                            Color.clear
                        }
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }

    private func page(widgets: [WidgetConfiguration], isActive: Bool) -> some View {
        HomeScreenPage(
            widgets: widgets,
            isEditMode: isEditMode,
            isActive: isActive,
            audioEngine: viewModel.audioEngine,
            fftConfig: services.fftConfiguration,
            zoomNamespace: zoomNamespace,
            reorderItems: $dashboardManager.widgets,
            draggedWidget: $viewModel.draggedWidget,
            onLaunch: { launchedFeature = FeatureLauncherDestination(widget: $0) },
            onDelete: { viewModel.deleteWidget($0) },
            onResize: { id, span in
                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                    dashboardManager.resizeHomeWidget(id: id, to: span)
                }
            },
            onUpdateSettings: { id, settings in
                dashboardManager.updateWidgetSettings(id: id, settings: settings)
            },
            onUpdateStyle: { id, style in
                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                    dashboardManager.setDisplayStyle(style, for: id)
                }
            },
            onSetEditMode: setEditMode,
            onSaveOrder: dashboardManager.saveConfiguration
        )
    }

    // MARK: Dots + dock

    /// Page indicator and dock share one glass group so they render as the
    /// same material; spacing 0 keeps the two shapes from merging.
    private var homeBottom: some View {
        FerriteGlassGroup(spacing: 0) {
            homeBottomStack
        }
    }

    private var homeBottomStack: some View {
        VStack(spacing: FerriteSpace.s) {
            HomePageIndicator(
                count: dashboardManager.isCustomMode ? 1 : PresetCatalogue.all.count,
                current: dashboardManager.isCustomMode ? 0 : pageSelection,
                onSelect: { index in
                    // Only the pager animates; the manager commits afterwards
                    // without an animation of its own.
                    // A tap isn't mid-swipe: mount the target (and its
                    // neighbours) first so it slides in already drawn.
                    mountedCenter = index
                    withAnimation(reduceMotion ? nil : FerriteMotion.standard) {
                        pageSelection = index
                    }
                }
            ) {
                HomeStatusLabel(
                    audioEngine: viewModel.audioEngine,
                    feedbackMessage: recordingFeedbackMessage
                )
            }

            ControlBarView(
                audioEngine: viewModel.audioEngine,
                style: .dock,
                onShowSettings: { viewModel.showSettings = true },
                onRecordingFeedbackChange: { recordingFeedbackMessage = $0 }
            )
        }
    }

    /// Commits the settled page to the manager once the paging animation is
    /// over. Swapping `widgets` and persisting mid-swipe made the pager
    /// stutter and jump; done afterwards (and without an animation
    /// transaction) nothing on screen changes, since the page already shows
    /// the preset's widgets.
    private func commitPageSelection(_ index: Int) {
        pageCommitTask?.cancel()
        guard !dashboardManager.isCustomMode else { return }
        pageCommitTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, pageSelection == index else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                // Settled: move the live-page window, then let the manager
                // follow. Both happen off-screen, after the motion.
                mountedCenter = index
                if dashboardManager.activePresetIndex != index {
                    dashboardManager.setActivePresetIndex(index, feedback: false)
                }
            }
        }
    }

    private func syncActivePresetStorage() {
        guard !dashboardManager.isCustomMode else { return }
        let id = dashboardManager.activePresetID
        if activePresetID != id {
            activePresetID = id
        }
    }

    private func widgetUndoSnackbar(_ toast: WidgetUndoToast) -> some View {
        HStack(spacing: 12) {
            Text("Widget entfernt")
                .font(.subheadline.weight(.medium))
            Spacer()
            Button("Rückgängig") {
                viewModel.undoWidgetDelete()
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .ferriteGlass()
        .padding(.horizontal, 20)
        .accessibilityIdentifier("widgetUndoSnackbar")
    }
}

struct WidgetDropDelegate: DropDelegate {
    let item: WidgetConfiguration
    @Binding var items: [WidgetConfiguration]
    @Binding var draggedItem: WidgetConfiguration?
    @Binding var dropTargetWidgetID: UUID?
    let isEnabled: Bool
    var onSave: () -> Void

    func performDrop(info: DropInfo) -> Bool {
        // draggedItem != nil rejects foreign text drags (iPad multitasking,
        // hardware-keyboard drags) that would otherwise trigger a spurious save.
        guard isEnabled, draggedItem != nil else { return false }
        dropTargetWidgetID = nil
        draggedItem = nil
        onSave()
        return true
    }

    func dropEntered(info: DropInfo) {
        guard isEnabled else { return }
        dropTargetWidgetID = item.id
        guard let draggedItem = draggedItem else { return }
        if draggedItem.id != item.id {
            guard let from = items.firstIndex(where: { $0.id == draggedItem.id }),
                  let to = items.firstIndex(where: { $0.id == item.id }) else { return }
            if items[to].id != draggedItem.id {
                withAnimation {
                    items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
                }
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard isEnabled else { return DropProposal(operation: .cancel) }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetWidgetID == item.id {
            dropTargetWidgetID = nil
        }
    }
}
