import SwiftUI

@main
struct OneMETApp: App {
    var body: some Scene {
        WindowGroup {
            DemoAwareRoot()
                // Theme is a fixed light palette — white cards, dark ink — with no dark
                // counterpart. Under iOS dark mode the system's own text and placeholder
                // colours flip to white and disappear on those cards, which is what made
                // the name and weight fields look empty while you typed. Pin the light
                // appearance until there is a real dark palette to switch to.
                .preferredColorScheme(.light)
        }
    }
}

/// Rebuilds the whole app when demo mode is switched (Settings ▸ Demo mode, TestFlight
/// only): a new RootView means new stores, and each store picks its data and keys for the
/// new mode as it starts.
struct DemoAwareRoot: View {
    @AppStorage(DemoMode.storageKey) private var demo = false

    var body: some View {
        RootView().id(demo && DemoMode.isAvailable)
    }
}

// Custom tab container (v2): Summary / Workouts / Plan / Settings, with a blurred
// floating TabBar, plus GlucoseDetail (from Summary) and WorkoutDetail (from
// Workouts) sliding overlays. Data from HealthDataStore; SampleData seeds previews.
// On first launch the whole thing is covered by WelcomeView until language and units
// are chosen.
struct RootView: View {
    @StateObject private var store = HealthDataStore()
    @StateObject private var profileStore = ProfileStore()
    @StateObject private var glucoseSource = GlucoseSourceStore()
    @StateObject private var loc = LocalizationStore()
    @StateObject private var subs = SubscriptionStore()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var tab: AppTab = .summary
    @State private var showGlucose = false
    @State private var openWorkout: WorkoutSession?
    /// Set by the Summary's closed-loop note; Settings consumes it on appear and opens
    /// Help & FAQ straight at the closed-loop page.
    @State private var openAidHelp = false
    private let accent = Theme.accent

    /// Display unit for every glucose value in the app (Settings ▸ Glucose Units).
    private var unit: GlucoseUnit { profileStore.profile.glucoseUnit }
    private var lang: AppLanguage { loc.language }
    private let anim = Animation.easeInOut(duration: 0.25)

    private var tabBinding: Binding<AppTab> {
        Binding(
            get: { tab },
            set: { newTab in
                withAnimation(anim) { showGlucose = false; openWorkout = nil }
                tab = newTab
            }
        )
    }

    var body: some View {
        // Fonts are sized through Font.app, which reads Theme.textScale. Set it before any
        // child body runs, then key the tree on the text size so every view is rebuilt when
        // it changes in iOS Settings — otherwise views whose inputs didn't change would keep
        // their old sizes until something else redrew them. Stores and the selected tab
        // live here, above the id, so they survive; only in-screen view state resets.
        let _ = Theme.setTextScale(dynamicTypeSize)
        ZStack(alignment: .bottom) {
            Theme.bg.ignoresSafeArea()

            currentScreen
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            TabBar(active: tabBinding, accent: accent, lang: lang)
                .zIndex(5)

            if showGlucose {
                GlucoseDetailView(accent: accent, unit: unit, lang: lang) {
                    withAnimation(anim) { showGlucose = false }
                }
                .background(Theme.bg.ignoresSafeArea())
                .transition(.move(edge: .trailing))
                .zIndex(2)
            }

            if let w = openWorkout {
                WorkoutDetailView(session: w, accent: accent, unit: unit, lang: lang) {
                    withAnimation(anim) { openWorkout = nil }
                }
                .background(Theme.bg.ignoresSafeArea())
                .transition(.move(edge: .trailing))
                .zIndex(3)
            }

            // First run: sits above everything, including the tab bar. Dismisses itself
            // by setting loc.hasOnboarded.
            if !loc.hasOnboarded {
                WelcomeView(loc: loc, profileStore: profileStore,
                            glucoseSource: glucoseSource, accent: accent)
                    .transition(.opacity)
                    .zIndex(20)
            }
        }
        .id(dynamicTypeSize)
        // The few system text styles in use get the same ceiling as Theme.textScale.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .ignoresSafeArea(edges: .bottom)
        .tint(accent)
        .environment(\.locale, lang.locale)
        .environmentObject(store)
        .environmentObject(profileStore)
        .environmentObject(glucoseSource)
        .environmentObject(loc)
        .environmentObject(subs)
        // One paywall for the whole app: the fuel-plan button and locked insights ask the
        // store for it, and the store runs whatever they wanted once someone subscribes.
        .sheet(isPresented: $subs.paywallShown, onDismiss: subs.paywallDismissed) {
            PaywallView(subs: subs, accent: accent, lang: lang)
        }
        .task {
            store.profile = profileStore.profile
            store.language = loc.language
            store.glucoseConfig = glucoseSource.config
            store.dexcomConfig = glucoseSource.dexcom
            store.libreConfig = glucoseSource.libre
            // Held back during first run. load() asks HealthKit for authorization, and
            // iOS shows that sheet exactly once per install — firing it here would spend
            // the one prompt before the user has seen a word of explanation, and leave the
            // welcome screen's "Allow access" button doing nothing visible.
            if loc.hasOnboarded { await store.load() }
        }
        // Setup finished: now do the launch load, including the Health prompt if the
        // welcome screen didn't already trigger it.
        .onChange(of: loc.hasOnboarded) { done in
            guard done else { return }
            Task { await store.load() }
        }
        .onChange(of: profileStore.profile) { newValue in
            store.profile = newValue
            Task { await store.refresh() }
        }
        // Insights, week labels, sport names and diagnostics are all generated inside the
        // store, so a language change has to re-run a refresh to restate them.
        .onChange(of: loc.language) { newLang in
            store.language = newLang
            Task { await store.refresh() }
        }
        .onChange(of: glucoseSource.config) { newConfig in
            store.glucoseConfig = newConfig
            store.startPolling()
            Task { await store.refresh() }
        }
        .onChange(of: glucoseSource.dexcom) { newValue in
            store.dexcomConfig = newValue
            store.startPolling()
            Task { await store.refresh() }
        }
        .onChange(of: glucoseSource.libre) { newValue in
            store.libreConfig = newValue
            store.startPolling()
            Task { await store.refresh() }
        }
        .onChange(of: scenePhase) { phase in
            // Nothing to refresh into while setup is still on screen.
            guard phase == .active, loc.hasOnboarded else { return }
            Task { await store.refresh() }
            // The free week may have run out while the app was in the background.
            Task { await subs.refreshFreeAccess() }
        }
    }

    @ViewBuilder
    private var currentScreen: some View {
        switch tab {
        case .summary:
            SummaryView(
                accent: accent,
                unit: unit,
                lang: lang,
                onOpenGlucose: { withAnimation(anim) { showGlucose = true } },
                onGoActivity: { tab = .workouts },
                onGoPlan: { tab = .plan },
                onOpenAidHelp: { openAidHelp = true; tab = .settings }
            )
        case .workouts:
            WorkoutsView(accent: accent, lang: lang, onOpenWorkout: { s in
                withAnimation(anim) { openWorkout = s }
            })
        case .plan:
            PlanView(accent: accent, lang: lang)
        case .settings:
            SettingsView(accent: accent, lang: lang, openAidHelp: $openAidHelp)
        }
    }
}

#Preview {
    RootView()
}
