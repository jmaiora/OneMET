import SwiftUI
import HealthKit

// HealthDataStore.swift — live HealthKit-backed data for the OneMET screens.
// Publishes a single HealthSnapshot; screens read store.data.*.
// Seeds from SampleData so previews/first-launch show content before HealthKit loads.

// MARK: - Supporting models

struct Rings {
    var move: RingMetric
    var exer: RingMetric
    var met:  RingMetric
}

struct DayEvent: Identifiable {
    let id = UUID()
    let date: Date
    let time: String
    let text: String
    let color: Color
}

// MARK: - Math helpers

enum HealthMath {
    /// kcal per (kg·min) for 1 MET (1 MET = 3.5 mlO₂/kg/min ≈ 0.0175 kcal/kg/min).
    static let metKcalFactor = 0.0175

    /// MET·min from total energy (active + basal) and body mass. Chosen methodology.
    static func metMin(totalKcal: Double, massKg: Double) -> Double {
        massKg > 0 ? totalKcal / (metKcalFactor * massKg) : 0
    }

    static func tir(_ vals: [Double],
                    lowT: Double = Theme.targetLow,
                    highT: Double = Theme.targetHigh) -> TimeInRange {
        guard !vals.isEmpty else { return TimeInRange(low: 0, inRange: 0, high: 0) }
        var low = 0, inr = 0, high = 0
        for v in vals {
            if v < lowT { low += 1 }
            else if v > highT { high += 1 }
            else { inr += 1 }
        }
        let n = Double(vals.count)
        return TimeInRange(
            low: Int((Double(low) / n * 100).rounded()),
            inRange: Int((Double(inr) / n * 100).rounded()),
            high: Int((Double(high) / n * 100).rounded())
        )
    }

    static func stddev(_ vals: [Double]) -> Double {
        guard vals.count > 1 else { return 0 }
        let m = vals.reduce(0, +) / Double(vals.count)
        let variance = vals.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(vals.count)
        return variance.squareRoot()
    }

    /// Glucose Management Indicator (%) from mean glucose (mg/dL).
    static func gmi(meanMgdl: Double) -> Double { 3.31 + 0.02392 * meanMgdl }

    /// Count of hypo excursions (transitions into < target low).
    static func lowEvents(_ vals: [Double], lowT: Double = Theme.targetLow) -> Int {
        var count = 0, below = false
        for v in vals {
            if v < lowT { if !below { count += 1; below = true } }
            else { below = false }
        }
        return count
    }
}

// MARK: - Snapshot

struct HealthSnapshot {
    // Glucose (today)
    var glucose: [Double] = []          // 5-min grid from midnight → last reading
    var currentIdx: Int = 0
    var runFrom: Int? = nil
    var runTo: Int? = nil
    var current: Double = 0
    var currentTrend: TrendArrow.Dir = .flat
    /// Five-level arrow from the change over the last ~15 min (EASD/ISPAD definition).
    var currentArrow: GlucoseArrow = .flat
    var avg: Double = 0
    var tir: TimeInRange = TimeInRange(low: 0, inRange: 0, high: 0)
    var lowestToday: Double = 0
    var highestToday: Double = 0
    var sdToday: Double = 0
    var hasGlucose: Bool = false
    var targetLow: Double = Theme.targetLow
    var targetHigh: Double = Theme.targetHigh

    // Activity
    var rings: Rings
    var steps: Int = 0
    var stepsGoal: Int = 10000
    var distanceKm: Double = 0
    var flights: Int = 0
    var metToday: Double = 0
    var metPeak: Double = 0
    var metByHour: [Double] = Array(repeating: 0, count: 12)
    var peakBucketLabel: String = "—"

    // Heart
    var heartCurrent: Int = 0
    var heartResting: Int = 0
    var heartLow: Int = 0
    var heartHigh: Int = 0
    var heartSeries: [Double] = Array(repeating: 0, count: 12)

    // Workouts / nutrition / events
    var workouts: [Workout] = []
    var workoutHistory: [WorkoutWeek] = []
    var todayWorkout: WorkoutSession? = nil     // primary session recorded today (drives the Summary glucose chart)
    var watchModel: String = ""             // detected Apple Watch model (from HealthKit)
    var nutrition: Nutrition = Nutrition(carbs: 0, carbsGoal: 200, insulinUnits: 0, meals: [])
    var events: [DayEvent] = []

    // History (14-day)
    var tirTrend: [Double] = []
    var metMinTrend: [Double] = []    // daily MET·min, last 14 days
    var corr: [CorrPoint] = []
    var avgTir14: Int = 0
    var tirDeltaVsPrior: Int = 0
    var gmi: Double = 0
    var avgGlucose14: Double = 0
    var avgMet14: Int = 0
    var lowEvents14: Int = 0
    var avgSteps14: Int = 0
    var workoutCount14: Int = 0
    /// Percent of readings below 70 mg/dL over the last 14 days; nil without CGM history.
    var tbr14: Double? = nil
    /// Workouts of 45 min or more per week, averaged over the last 4 weeks; nil if unknown.
    var longSessionsPerWeek: Double? = nil
    /// EASD hypoglycaemia-risk group the fuel plan uses (Fig. 2).
    var risk: RiskAssessment = .unknown

    // Insight banner. Empty means "no workout today" — the view supplies the localized
    // placeholder, so this doesn't have to know the language.
    var insight: String = ""

    var unit: String = "mg/dL"

    /// Mock snapshot mirroring the original SampleData mock (previews / first paint).
    static var mock: HealthSnapshot {
        var s = HealthSnapshot(rings: Rings(move: SampleData.rings.move,
                                            exer: SampleData.rings.exer,
                                            met:  SampleData.rings.met))
        s.glucose = SampleData.glucose
        s.currentIdx = SampleData.currentIdx
        s.runFrom = 192; s.runTo = 216
        s.current = SampleData.current
        s.currentTrend = .down
        s.currentArrow = .falling
        s.avg = SampleData.avg
        s.tir = SampleData.tir
        s.lowestToday = 68; s.highestToday = 191; s.sdToday = 32
        s.hasGlucose = true
        s.steps = SampleData.steps; s.stepsGoal = SampleData.stepsGoal
        s.distanceKm = 6.6; s.flights = 11
        s.metToday = 349; s.metPeak = 9.1; s.metByHour = SampleData.metByHour  // 349 MET·min = ring dose; 9.1 = peak intensity
        s.heartCurrent = SampleData.heart.current; s.heartResting = SampleData.heart.resting
        s.heartLow = SampleData.heart.range.low; s.heartHigh = SampleData.heart.range.high
        s.heartSeries = SampleData.heart.series
        s.workouts = SampleData.workouts
        s.workoutHistory = SampleData.workoutHistory
        s.watchModel = "Apple Watch"
        s.todayWorkout = SampleData.workoutHistory.first?.sessions.first
        s.nutrition = SampleData.nutrition
        s.tirTrend = SampleData.tirTrend
        s.metMinTrend = [0, 210, 0, 290, 150, 0, 340, 180, 0, 260, 300, 0, 220, 349]
        s.corr = SampleData.corr
        s.avgTir14 = 82; s.tirDeltaVsPrior = 8; s.gmi = 6.4; s.avgGlucose14 = SampleData.avg
        s.avgMet14 = 210; s.lowEvents14 = 3; s.avgSteps14 = 9140; s.workoutCount14 = 9
        s.tbr14 = 3; s.longSessionsPerWeek = 2.5
        s.risk = assessRiskGroup(sessionsPerWeek: 2.5, tbrPct: 3, unaware: false, severeHypo: false,
                                 setting: .automatic)
        // Mirrors what workoutInsight() produces for the seeded 4:08 PM run, so previews
        // show the same sentence the Workout detail screen would.
        s.insight = s.todayWorkout?.insight ?? ""
        return s
    }
}

// MARK: - Store

@MainActor
final class HealthDataStore: ObservableObject {
    @Published var data: HealthSnapshot = .mock
    @Published var isLoading = false
    @Published var authorized = false          // true only once we've actually READ something
    @Published var statusMessage: String? = nil
    @Published var needsHealthAccess = false   // HealthKit would still show a permission sheet
    @Published var workoutDiagnostic: String? = nil   // why the workout list is empty
    /// Latest body mass Health reports, nil until a refresh has read one. Separate from
    /// `profile.weightKg`, which is the manual override — the Profile screen shows this
    /// when there is no override, so the field isn't blank for someone who never typed a
    /// weight (setup doesn't ask for one any more).
    @Published private(set) var healthMassKg: Double? = nil

    /// The user's personal data; set by the app before loading. Drives mass, MET goal, glucose range.
    var profile = UserProfile()

    /// Display language. Sentences generated here (insights, diagnostics, sport names)
    /// are built at refresh time, so RootView re-refreshes when this changes.
    var language: AppLanguage = .en { didSet { configureFormatters() } }

    /// Glucose source config. When a remote source is active, glucose comes from there
    /// (low latency); HealthKit otherwise.
    var glucoseConfig = NightscoutConfig()
    var dexcomConfig = DexcomConfig()
    var libreConfig = LibreLinkUpConfig()

    private let svc = HealthKitService()
    private let cal = Calendar.current

    /// Body mass last resolved for the MET maths, remembered between refreshes.
    ///
    /// Setup doesn't ask for a weight any more, so `profile.weightKg` is nil unless
    /// someone pinned one in Settings, and the real figure comes from Health — an async
    /// read the fast glucose poll has no business repeating every minute. Caching it
    /// keeps the two refresh paths agreeing: before this, the poll fell back to a flat
    /// 70 kg, so today's MET·minutes jumped every time it ran and settled again on the
    /// next full refresh.
    private var cachedMassKg: Double = 70
    /// Risk group the workout insights use for their carbohydrate threshold. Set from the
    /// freshest inputs available before sessions are built; the full assessment lands in
    /// `data.risk` at the end of each refresh.
    private var insightRiskGroup: RiskGroup = .low

    /// Workouts removed from OneMET with a swipe in the Workouts tab. HealthKit only lets an
    /// app delete samples it wrote itself, and OneMET writes none, so the session stays in
    /// Apple Health; OneMET leaves it out of everything it derives from workouts instead —
    /// history, today's insight and curve, MET·minutes, the risk group's session count.
    /// Not static: the demo switch rebuilds the store, and the key has to follow it.
    private var hiddenWorkoutsKey: String { DemoMode.key("hiddenWorkoutIDs") }
    private var hiddenWorkoutIDs = Set(UserDefaults.standard.stringArray(forKey: DemoMode.key("hiddenWorkoutIDs")) ?? [])

    /// Health's workouts in the window, minus the ones removed from OneMET.
    private func workouts(from: Date, to: Date) async throws -> [HKWorkout] {
        try await svc.workouts(from: from, to: to).filter { !hiddenWorkoutIDs.contains($0.uuid.uuidString) }
    }

    /// Removes a session from OneMET (see `hiddenWorkoutIDs`). It disappears from the list at
    /// once; the refresh then recomputes the rings, today's insight and the risk group.
    func deleteWorkout(_ session: WorkoutSession) {
        hiddenWorkoutIDs.insert(session.id)
        UserDefaults.standard.set(Array(hiddenWorkoutIDs), forKey: hiddenWorkoutsKey)
        data.workoutHistory = data.workoutHistory.compactMap { week in
            let kept = week.sessions.filter { $0.id != session.id }
            return kept.isEmpty ? nil : WorkoutWeek(label: week.label, sessions: kept)
        }
        if data.todayWorkout?.id == session.id {
            data.todayWorkout = nil
            data.insight = ""
        }
        Task { await refresh() }
    }
    private var pollTask: Task<Void, Never>?
    /// One glucose fetch per refresh, shared by the day chart and every workout curve.
    private var glucoseCache: (from: Date, to: Date, readings: [(date: Date, v: Double)])?

    /// Unified glucose read — Nightscout when active (falls back to HealthKit on error), else HealthKit.
    private func glucoseReadings(from: Date, to: Date) async -> [(date: Date, v: Double)] {
        // Serve from the per-refresh cache when the window is already covered. Each workout
        // used to issue its own Nightscout request; any that failed were swallowed by `try?`
        // and fell back to (hours-lagging) HealthKit, which left the during-workout stretch
        // stale while the rest of the day — a single successful request — looked correct.
        if let c = glucoseCache, c.from <= from, c.to >= to {
            return c.readings.filter { $0.date >= from && $0.date <= to }
        }
        return await fetchGlucose(from: from, to: to)
    }

    /// Fetch glucose from the active remote source — Dexcom Share, LibreLinkUp, else
    /// Nightscout — falling back to HealthKit when none is active or a request fails /
    /// returns empty.
    ///
    /// Follower services only retain a short window (Share ~24 h, LibreLinkUp ~12 h) and
    /// answer a longer request with a silently truncated set. Handing that to the 14-day
    /// stats would compute them from half a day of data, so anything past a source's
    /// retention skips it and drops through to Nightscout or HealthKit, which hold history.
    private func fetchGlucose(from: Date, to: Date) async -> [(date: Date, v: Double)] {
        let span = to.timeIntervalSince(from)

        if dexcomConfig.isActive, span <= DexcomShareClient.maxLookback {
            if let r = try? await DexcomShareClient(config: dexcomConfig).entries(from: from, to: to), !r.isEmpty {
                return r
            }
        }
        if libreConfig.isActive, span <= LibreLinkUpClient.maxLookback {
            if let r = try? await LibreLinkUpClient(config: libreConfig).entries(from: from, to: to), !r.isEmpty {
                return r
            }
        }
        if glucoseConfig.isActive {
            if let r = try? await NightscoutClient(config: glucoseConfig).entries(from: from, to: to), !r.isEmpty {
                return r
            }
        }
        let samples = (try? await svc.samples(.bloodGlucose, from: from, to: to, ascending: true)) ?? []
        let unit = HealthKitService.mgdl
        return samples.map { (date: $0.startDate, v: $0.quantity.doubleValue(for: unit)) }
    }

    /// Fetch a glucose span once and cache it for this refresh, so the day chart and every
    /// workout curve slice the same dataset instead of each issuing its own request.
    private func primeGlucose(from: Date, to: Date) async {
        let r = await fetchGlucose(from: from, to: to)
        if !r.isEmpty { glucoseCache = (from, to, r) }
    }

    // Date formatters follow the chosen language, so "Fri, Jun 19" becomes "vie, 19 jun"
    // in Spanish. Reconfigured in place rather than rebuilt — DateFormatter construction
    // is expensive and these are hit once per workout per refresh.
    private let timeFmt = DateFormatter()
    private let dayFmt = DateFormatter()

    init() { configureFormatters() }

    private func configureFormatters() {
        timeFmt.locale = language.locale
        timeFmt.setLocalizedDateFormatFromTemplate("j:mm")
        dayFmt.locale = language.locale
        dayFmt.setLocalizedDateFormatFromTemplate("EEE d MMM")
    }

    /// Demo mode's data: the sample snapshot, minus any sample workout deleted in the demo.
    private func demoSnapshot() -> HealthSnapshot {
        var s = HealthSnapshot.mock
        // Dated around today and written in the app's language, like real sessions.
        s.workoutHistory = SampleData.sampleWorkouts(now: Date(), lang: language)
        s.todayWorkout = s.workoutHistory.first?.sessions.first
        s.insight = s.todayWorkout?.insight ?? ""
        s.workoutHistory = s.workoutHistory.compactMap { week in
            let kept = week.sessions.filter { !hiddenWorkoutIDs.contains($0.id) }
            return kept.isEmpty ? nil : WorkoutWeek(label: week.label, sessions: kept)
        }
        if let tw = s.todayWorkout, hiddenWorkoutIDs.contains(tw.id) {
            s.todayWorkout = nil
            s.insight = ""
        }
        return s
    }

    func load() async {
        // Demo mode never asks for or reads Apple Health, and starts no glucose polling.
        if DemoMode.isOn { data = demoSnapshot(); return }
        guard HealthKitService.isAvailable else {
            statusMessage = language.t("diag.unavailable")
            return
        }
        do {
            try await svc.requestAuthorization()
        } catch {
            statusMessage = language.t("diag.authFailed", error.localizedDescription)
        }
        // NOTE: requestAuthorization succeeding does NOT mean the user granted anything —
        // HealthKit deliberately hides read grants. Treat "we actually read data" as the truth.
        needsHealthAccess = await svc.shouldRequestAuthorization()
        await refresh()
        startPolling()
    }

    /// Re-prompt for Health access and reload. Useful after an iOS update resets permissions.
    func reRequestHealthAccess() async {
        do {
            try await svc.requestAuthorization()
            statusMessage = nil
        } catch {
            statusMessage = "Health access request failed: \(error.localizedDescription)"
        }
        needsHealthAccess = await svc.shouldRequestAuthorization()
        await refresh()
    }

    /// Five-level trend from the change over ~15 min, the window EASD/ISPAD arrows are
    /// defined on. Uses the reading 10–25 min before the latest, scaled to 15 min; falls
    /// back to the last two readings when the gap is too short or too long.
    nonisolated static func arrow(_ readings: [(date: Date, v: Double)]) -> GlucoseArrow {
        guard let last = readings.last, readings.count >= 2 else { return .flat }
        if let ref = readings.last(where: {
            let gap = last.date.timeIntervalSince($0.date)
            return gap >= 10 * 60 && gap <= 25 * 60
        }) {
            let mins = last.date.timeIntervalSince(ref.date) / 60
            return GlucoseArrow(per15Min: (last.v - ref.v) / mins * 15)
        }
        let prev = readings[readings.count - 2]
        let mins = max(1, last.date.timeIntervalSince(prev.date) / 60)
        return GlucoseArrow(per15Min: (last.v - prev.v) / mins * 15)
    }

    /// Manual override if there is one, else Health's latest body mass, else a default.
    /// Remembers the answer in `cachedMassKg` for the fast poll to reuse.
    private func resolveMassKg() async -> Double {
        let hkMass = try? await svc.latest(.bodyMass, unit: .gramUnit(with: .kilo))
        healthMassKg = hkMass
        cachedMassKg = profile.weightKg ?? hkMass ?? 70
        return cachedMassKg
    }

    func refresh() async {
        if DemoMode.isOn { data = demoSnapshot(); return }
        isLoading = true
        defer { isLoading = false }
        glucoseCache = nil          // always re-read the source on an explicit refresh

        let now = Date()
        let startOfDay = cal.startOfDay(for: now)
        let massKg = await resolveMassKg()

        var snap = HealthSnapshot(rings: Rings(
            move: RingMetric(value: 0, goal: 500, unit: "KCAL"),
            exer: RingMetric(value: 0, goal: 30,  unit: "MIN"),
            met:  RingMetric(value: 0, goal: Double(profile.dailyMetGoal), unit: "MET·MIN")
        ))
        snap.targetLow = profile.glucoseLow
        snap.targetHigh = profile.glucoseHigh

        await loadGlucoseToday(&snap, startOfDay: startOfDay, now: now)
        await loadActivityToday(&snap, startOfDay: startOfDay, now: now)
        await loadHeartToday(&snap, startOfDay: startOfDay, now: now)
        await loadWorkoutsToday(&snap, startOfDay: startOfDay, now: now, massKg: massKg)
        await loadWorkoutHistory(&snap, now: now, massKg: massKg)
        await loadNutritionToday(&snap, startOfDay: startOfDay, now: now)
        buildEvents(&snap)
        await loadHistory(&snap, now: now, massKg: massKg)
        snap.risk = assessRiskGroup(sessionsPerWeek: snap.longSessionsPerWeek, tbrPct: snap.tbr14,
                                    unaware: profile.hypoUnaware, severeHypo: profile.severeHypoRecent,
                                    setting: profile.riskGroupSetting)
        insightRiskGroup = snap.risk.group

        // Read grants are opaque in HealthKit — infer access from actually having data.
        if snap.hasGlucose || snap.steps > 0 || !snap.workoutHistory.isEmpty { authorized = true }

        data = snap
    }

    /// Fast refresh used by the Nightscout poll: today's glucose *and* today's workout
    /// curves. The curves matter — the poll previously refreshed only the day chart, so the
    /// during-workout stretch stayed frozen at the last full refresh while the rest of the
    /// day kept updating every minute.
    func refreshGlucose() async {
        guard !DemoMode.isOn else { return }
        let now = Date()
        let startOfDay = cal.startOfDay(for: now)
        var snap = data

        // One glucose read for today, shared by the day chart and today's workout curves.
        glucoseCache = nil
        await primeGlucose(from: startOfDay.addingTimeInterval(-60 * 60),
                           to: now.addingTimeInterval(60 * 60))

        await loadGlucoseToday(&snap, startOfDay: startOfDay, now: now)
        // The Settings override wins the moment it's set; otherwise reuse what the last
        // full refresh read from Health rather than issuing another read here.
        let massKg = profile.weightKg ?? cachedMassKg
        await loadWorkoutsToday(&snap, startOfDay: startOfDay, now: now, massKg: massKg)
        await refreshTodayWorkouts(&snap, startOfDay: startOfDay, now: now, massKg: massKg)
        data = snap
    }

    /// Rebuild today's sessions so the Summary hero curve and the Workouts rows stay live
    /// between full refreshes (they are what render the during-workout glucose).
    private func refreshTodayWorkouts(_ snap: inout HealthSnapshot, startOfDay: Date, now: Date, massKg: Double) async {
        guard let wks = try? await workouts(from: startOfDay, to: now), !wks.isEmpty else { return }

        var rebuilt: [WorkoutSession] = []
        for w in wks { rebuilt.append(await buildSession(w, massKg: massKg)) }

        // Longest session drives the Summary glucose hero.
        if let primaryIdx = wks.indices.max(by: { wks[$0].duration < wks[$1].duration }) {
            snap.todayWorkout = rebuilt[primaryIdx]
        }
        // Keep the Workouts tab in sync for the same sessions.
        let byId = Dictionary(rebuilt.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        snap.workoutHistory = snap.workoutHistory.map { week in
            WorkoutWeek(label: week.label, sessions: week.sessions.map { byId[$0.id] ?? $0 })
        }
        syncInsight(&snap)
    }

    /// Poll the glucose source about once a minute (only meaningful when Nightscout is active).
    func startPolling() {
        pollTask?.cancel()
        guard !DemoMode.isOn else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard let self else { return }
                if self.dexcomConfig.isActive || self.libreConfig.isActive
                    || self.glucoseConfig.isActive { await self.refreshGlucose() }
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: Glucose (today)

    private func loadGlucoseToday(_ snap: inout HealthSnapshot, startOfDay: Date, now: Date) async {
        let readings = await glucoseReadings(from: startOfDay, to: now)
        guard !readings.isEmpty else { return }

        // Build a 5-min grid from midnight, forward/back filled.
        var grid = [Double?](repeating: nil, count: 288)
        for r in readings {
            let slot = max(0, min(287, Int(r.date.timeIntervalSince(startOfDay) / 300)))
            grid[slot] = r.v
        }
        var last: Double? = nil
        for i in 0..<288 { if let v = grid[i] { last = v } else { grid[i] = last } }
        if let first = readings.first?.v {
            for i in 0..<288 { if grid[i] == nil { grid[i] = first } else { break } }
        }
        let lastSlot = max(0, min(287, Int(now.timeIntervalSince(startOfDay) / 300)))
        let fallback = readings.first!.v
        snap.glucose = (0...lastSlot).map { grid[$0] ?? fallback }
        snap.currentIdx = snap.glucose.count - 1

        let vals = readings.map { $0.v }
        snap.current = readings.last!.v
        if readings.count >= 2 {
            let d = readings.last!.v - readings[readings.count - 2].v
            snap.currentTrend = d > 3 ? .up : (d < -3 ? .down : .flat)
            snap.currentArrow = Self.arrow(readings)
        }
        snap.avg = (vals.reduce(0, +) / Double(vals.count)).rounded()
        snap.tir = HealthMath.tir(vals, lowT: profile.glucoseLow, highT: profile.glucoseHigh)
        snap.lowestToday = vals.min() ?? 0
        snap.highestToday = vals.max() ?? 0
        snap.sdToday = HealthMath.stddev(vals).rounded()
        snap.hasGlucose = true
    }

    private func slot(_ date: Date, _ startOfDay: Date) -> Int {
        max(0, min(287, Int(date.timeIntervalSince(startOfDay) / 300)))
    }

    private func glucoseAt(_ date: Date, snap: HealthSnapshot, startOfDay: Date) -> Double? {
        guard snap.hasGlucose, !snap.glucose.isEmpty else { return nil }
        let i = min(snap.glucose.count - 1, slot(date, startOfDay))
        return i >= 0 ? snap.glucose[i] : nil
    }

    // MARK: Activity (today)

    private func loadActivityToday(_ snap: inout HealthSnapshot, startOfDay: Date, now: Date) async {
        // Rings from the Activity summary (authoritative for Move/Exercise goals).
        if let summ = try? await svc.activitySummaryToday() {
            let moveVal = summ.activeEnergyBurned.doubleValue(for: .kilocalorie())
            let moveGoal = summ.activeEnergyBurnedGoal.doubleValue(for: .kilocalorie())
            let exVal = summ.appleExerciseTime.doubleValue(for: .minute())
            let exGoal = summ.appleExerciseTimeGoal.doubleValue(for: .minute())
            snap.rings.move = RingMetric(value: moveVal.rounded(), goal: moveGoal > 0 ? moveGoal : 500, unit: "KCAL")
            snap.rings.exer = RingMetric(value: exVal.rounded(), goal: exGoal > 0 ? exGoal : 30, unit: "MIN")
        }

        snap.steps = Int((try? await svc.sum(.stepCount, unit: .count(), from: startOfDay, to: now)) ?? 0)
        snap.distanceKm = ((try? await svc.sum(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), from: startOfDay, to: now)) ?? 0)
        snap.flights = Int((try? await svc.sum(.flightsClimbed, unit: .count(), from: startOfDay, to: now)) ?? 0)
        // MET is derived from Apple's per-workout METs in loadWorkoutsToday.
    }

    // MARK: Heart (today)

    private func loadHeartToday(_ snap: inout HealthSnapshot, startOfDay: Date, now: Date) async {
        let unit = HealthKitService.bpm
        snap.heartCurrent = Int(((try? await svc.latest(.heartRate, unit: unit)) ?? 0).rounded())
        snap.heartResting = Int(((try? await svc.latest(.restingHeartRate, unit: unit)) ?? 0).rounded())

        if let hr = try? await svc.samples(.heartRate, from: startOfDay, to: now, ascending: true), !hr.isEmpty {
            let vals = hr.map { $0.quantity.doubleValue(for: unit) }
            snap.heartLow = Int(vals.min() ?? 0)
            snap.heartHigh = Int(vals.max() ?? 0)
        }
        if let series = try? await svc.bucketAverages(.heartRate, unit: unit, from: startOfDay, to: now, hours: 2, count: 12) {
            snap.heartSeries = series
        }
    }

    // MARK: Workouts (today)

    private func loadWorkoutsToday(_ snap: inout HealthSnapshot, startOfDay: Date, now: Date, massKg: Double) async {
        guard let wks = try? await workouts(from: startOfDay, to: now), !wks.isEmpty else { return }

        var out: [Workout] = []
        var metMinTotal = 0.0
        for w in wks {
            let kcal = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
                ?? (w.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0)
            let distM = w.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
                ?? (w.totalDistance?.doubleValue(for: .meter()) ?? 0)
            let mins = w.duration / 60
            let avgMet = workoutMET(w, massKg: massKg)   // Apple MET; energy estimate only if absent
            metMinTotal += avgMet * mins
            let avgHR = Int((try? await svc.average(.heartRate, unit: HealthKitService.bpm, from: w.startDate, to: w.endDate)) ?? 0)

            var delta = 0
            if let gStart = glucoseAt(w.startDate, snap: snap, startOfDay: startOfDay),
               let gEnd = glucoseAt(w.endDate, snap: snap, startOfDay: startOfDay) {
                delta = Int((gEnd - gStart).rounded())
            }
            out.append(Workout(
                name: workoutName(w.workoutActivityType),
                time: timeFmt.string(from: w.startDate),
                dur: "\(Int(mins.rounded())) \(language.t("workouts.min"))",
                dist: distM > 0 ? String(format: "%.1f km", distM / 1000) : "—",
                kcal: Int(kcal.rounded()),
                avgMet: (avgMet * 10).rounded() / 10,
                hr: avgHR,
                glucoseDelta: delta
            ))
        }
        snap.workouts = out
        snap.metPeak = out.map { $0.avgMet }.max() ?? 0            // peak intensity (MET)
        snap.metToday = metMinTotal.rounded()                      // ring dose (MET·min)
        snap.rings.met = RingMetric(value: snap.metToday, goal: Double(profile.dailyMetGoal), unit: "MET·MIN")

        // Primary workout drives the glucose-chart RUN band. The insight banner is NOT
        // written here: it comes verbatim from today's WorkoutSession (see syncInsight)
        // so the Summary banner and the Workout detail screen can never disagree.
        if let primary = wks.max(by: { $0.duration < $1.duration }) {
            snap.runFrom = slot(primary.startDate, startOfDay)
            snap.runTo = slot(primary.endDate, startOfDay)
        }
    }

    /// The Summary "Activity Insight" banner shows exactly the sentence the Workout
    /// detail screen shows for the same session — one source of truth, one delta.
    private func syncInsight(_ snap: inout HealthSnapshot) {
        snap.unit = profile.glucoseUnit.rawValue
        if let tw = snap.todayWorkout {
            snap.insight = tw.insight
        }
    }

    /// Apple's average MET for a workout, from HKMetadataKeyAverageMETs (unit kcal/(kg·hr) ≡ MET).
    private func appleMET(_ w: HKWorkout) -> Double? {
        guard let q = w.metadata?[HKMetadataKeyAverageMETs] as? HKQuantity else { return nil }
        let metUnit = HKUnit.kilocalorie().unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .hour()))
        let v = q.doubleValue(for: metUnit)
        return v > 0 ? v : nil
    }

    /// Workout MET intensity: Apple's value when present, else an energy/mass estimate (+1 resting).
    private func workoutMET(_ w: HKWorkout, massKg: Double) -> Double {
        if let a = appleMET(w) { return (a * 10).rounded() / 10 }
        let kcal = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            ?? (w.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0)
        let mins = w.duration / 60
        let est = (mins > 0 && massKg > 0) ? (kcal / mins) / (HealthMath.metKcalFactor * massKg) + 1 : 0
        return (est * 10).rounded() / 10
    }

    /// Stable id for a HealthKit activity type — also the localization key suffix.
    private func workoutKey(_ t: HKWorkoutActivityType) -> String {
        switch t {
        case .running: return "run"
        case .walking: return "walk"
        case .cycling: return "cycling"
        case .swimming: return "swim"
        case .hiking: return "hike"
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "strength"
        case .highIntensityIntervalTraining: return "hiit"
        case .yoga: return "yoga"
        case .soccer, .basketball, .handball, .volleyball, .rugby, .hockey, .americanFootball,
             .australianFootball, .lacrosse, .cricket, .baseball, .softball, .waterPolo:
            return "team"
        default: return "workout"
        }
    }

    private func workoutName(_ t: HKWorkoutActivityType) -> String {
        language.t("sport.\(workoutKey(t))")
    }

    private func sportIcon(_ t: HKWorkoutActivityType) -> String {
        switch t {
        case .running: return "run"
        case .walking, .hiking: return "shoe"
        case .cycling: return "bike"
        case .swimming: return "drop"
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "flame"
        case .highIntensityIntervalTraining: return "activity"
        case .soccer, .basketball, .handball, .volleyball, .rugby, .hockey, .americanFootball,
             .australianFootball, .lacrosse, .cricket, .baseball, .softball, .waterPolo:
            return "team"
        default: return "run"
        }
    }

    /// Best-guess Apple Watch marketing name from the most recent workout's recording device.
    private func appleWatchModel(from wks: [HKWorkout]) -> String {
        let pt = wks.sorted { $0.startDate > $1.startDate }
            .compactMap { $0.sourceRevision.productType }
            .first { $0.hasPrefix("Watch") }
        guard let pt else { return "" }
        return watchMarketingName(pt)
    }

    /// Map an Apple Watch product identifier (e.g. "Watch6,14") to a marketing name.
    /// Unknown/newer identifiers fall back to the generic "Apple Watch" rather than a wrong series.
    private func watchMarketingName(_ productType: String) -> String {
        let nums = productType.replacingOccurrences(of: "Watch", with: "").split(separator: ",")
        guard nums.count == 2, let major = Int(nums[0]), let minor = Int(nums[1]) else { return "Apple Watch" }
        switch (major, minor) {
        case (1, _):                             return "Apple Watch (1st gen)"
        case (2, 6), (2, 7):                     return "Apple Watch Series 1"
        case (2, _):                             return "Apple Watch Series 2"
        case (3, _):                             return "Apple Watch Series 3"
        case (4, _):                             return "Apple Watch Series 4"
        case (5, 9), (5, 10), (5, 11), (5, 12):  return "Apple Watch SE"
        case (5, _):                             return "Apple Watch Series 5"
        case (6, 1), (6, 2), (6, 3), (6, 4):     return "Apple Watch Series 6"
        case (6, 6), (6, 7), (6, 8), (6, 9):     return "Apple Watch Series 7"
        case (6, 10), (6, 11), (6, 12), (6, 13): return "Apple Watch SE (2nd gen)"
        case (6, 14), (6, 15), (6, 16), (6, 17): return "Apple Watch Series 8"
        case (6, 18):                            return "Apple Watch Ultra"
        case (7, 1), (7, 2), (7, 3), (7, 4):     return "Apple Watch Series 9"
        case (7, 5):                             return "Apple Watch Ultra 2"
        case (7, 8), (7, 9), (7, 10), (7, 11):   return "Apple Watch Series 10"
        default:                                 return "Apple Watch"
        }
    }

    // MARK: Workout history (last 6 weeks, grouped by week)

    private func startOfWeek(_ d: Date) -> Date {
        cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d)
    }

    private func loadWorkoutHistory(_ snap: inout HealthSnapshot, now: Date, massKg: Double) async {
        let start = cal.date(byAdding: .day, value: -42, to: cal.startOfDay(for: now))!

        var wks: [HKWorkout] = []
        do {
            wks = try await workouts(from: start, to: now)
        } catch {
            workoutDiagnostic = language.t("diag.readFailed", error.localizedDescription)
            return
        }

        if wks.isEmpty {
            // HealthKit returns an empty array (not an error) when read access is denied,
            // so probe a wider window to tell "no access" apart from "none in 6 weeks".
            let anyEver = await svc.hasAnyWorkoutsEver()
            workoutDiagnostic = language.t(anyEver ? "diag.noneIn6w" : "diag.noAccess")
            return
        }
        workoutDiagnostic = nil
        authorized = true      // we genuinely read data, so access is real
        snap.watchModel = appleWatchModel(from: wks)

        // EASD Fig. 2 exercise routine: sessions of 45 min or more per week, over 4 weeks.
        let fourWeeksAgo = cal.date(byAdding: .day, value: -28, to: now)!
        let longCount = wks.filter { $0.startDate >= fourWeeksAgo && $0.duration >= 45 * 60 }.count
        snap.longSessionsPerWeek = Double(longCount) / 4
        insightRiskGroup = assessRiskGroup(sessionsPerWeek: snap.longSessionsPerWeek, tbrPct: data.tbr14,
                                           unaware: profile.hypoUnaware, severeHypo: profile.severeHypoRecent,
                                           setting: profile.riskGroupSetting).group

        // Single glucose read covering every session window (30 min before the earliest
        // workout → 60 min past now), so no session falls back to stale HealthKit data.
        if let earliest = wks.map({ $0.startDate }).min() {
            await primeGlucose(from: earliest.addingTimeInterval(-30 * 60),
                               to: now.addingTimeInterval(60 * 60))
        }

        let nowWeek = startOfWeek(now)
        var buckets: [Int: [(date: Date, session: WorkoutSession)]] = [:]
        var todayCandidates: [(dur: Double, session: WorkoutSession)] = []

        for w in wks {
            let weeksAgo = max(0, (cal.dateComponents([.day], from: startOfWeek(w.startDate), to: nowWeek).day ?? 0) / 7)
            guard weeksAgo <= 5 else { continue }
            let session = await buildSession(w, massKg: massKg)
            if cal.isDate(w.startDate, inSameDayAs: now) { todayCandidates.append((w.duration, session)) }
            buckets[weeksAgo, default: []].append((w.startDate, session))
        }

        let weeks = buckets.keys.sorted().map { k in
            WorkoutWeek(label: weekLabel(k, lang: language),
                        sessions: buckets[k]!.sorted { $0.date > $1.date }.map { $0.session })
        }
        if !weeks.isEmpty { snap.workoutHistory = weeks }
        // Primary (longest) workout today drives the Summary glucose chart + insight.
        snap.todayWorkout = todayCandidates.max(by: { $0.dur < $1.dur })?.session
        syncInsight(&snap)
    }

    private func buildSession(_ w: HKWorkout, massKg: Double) async -> WorkoutSession {
        let durMin = Int((w.duration / 60).rounded())
        let kcal = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            ?? (w.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0)
        let distM = w.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
            ?? (w.totalDistance?.doubleValue(for: .meter()) ?? 0)
        let avgMet = workoutMET(w, massKg: massKg)
        let avgHR = Int((try? await svc.average(.heartRate, unit: HealthKitService.bpm, from: w.startDate, to: w.endDate)) ?? 0)

        // Glucose curve: 30 min before → during → 60 min after, on a 5-min grid.
        let preMin = 30, postMin = 60
        let winStart = w.startDate.addingTimeInterval(-Double(preMin) * 60)
        let winEnd = w.endDate.addingTimeInterval(Double(postMin) * 60)
        let readings = await glucoseReadings(from: winStart, to: winEnd).map { (t: $0.date, v: $0.v) }

        let totalMin = winEnd.timeIntervalSince(winStart) / 60
        let count = max(2, Int(totalMin / 5) + 1)
        var grid = [Double?](repeating: nil, count: count)
        for r in readings {
            let idx = max(0, min(count - 1, Int(r.t.timeIntervalSince(winStart) / 300)))
            grid[idx] = r.v
        }
        var last: Double? = readings.first?.v
        for i in 0..<count { if let v = grid[i] { last = v } else { grid[i] = last } }
        let curve: [Double] = grid.map { $0 ?? (readings.first?.v ?? 0) }

        let activityStart = min(count - 1, preMin / 5)
        let activityEnd = min(count - 1, activityStart + max(2, durMin / 5))
        var delta = 0
        if !readings.isEmpty {
            delta = Int((curve[activityEnd] - curve[activityStart]).rounded())
        }
        // Lowest point from the start of the session through the post-exercise hour.
        // Post-session lows are the real risk, so the window deliberately runs past the
        // end of the workout rather than stopping at activityEnd.
        let nadir: Double? = readings.isEmpty ? nil : curve[activityStart...].min()
        // The reading the session began on — decides whether carbohydrate advice can
        // sensibly point at "before" it.
        let startGlucose: Double? = readings.isEmpty ? nil : curve[activityStart]

        let name = workoutName(w.workoutActivityType)
        return WorkoutSession(
            id: w.uuid.uuidString,
            name: name,
            sportId: workoutKey(w.workoutActivityType),
            icon: sportIcon(w.workoutActivityType),
            day: dayFmt.string(from: w.startDate),
            time: timeFmt.string(from: w.startDate),
            dur: "\(durMin) \(language.t("workouts.min"))",
            durMin: durMin,
            dist: distM > 0 ? String(format: "%.1f km", distM / 1000) : "—",
            kcal: Int(kcal.rounded()),
            avgMet: avgMet,
            hr: avgHR,
            glucoseDelta: delta,
            curve: readings.isEmpty ? [] : curve,
            activityStart: activityStart,
            activityEnd: activityEnd,
            insight: workoutInsight(name: name, durMin: durMin, delta: delta,
                                    startMgdl: startGlucose, nadirMgdl: nadir,
                                    kind: ExerciseKind(sportId: workoutKey(w.workoutActivityType)),
                                    group: insightRiskGroup,
                                    weightKg: massKg,
                                    intervalMin: profile.carbIntervalMin,
                                    unit: profile.glucoseUnit, lang: language)
        )
    }

    // MARK: Nutrition (today)

    private func loadNutritionToday(_ snap: inout HealthSnapshot, startOfDay: Date, now: Date) async {
        let carbs = (try? await svc.sum(.dietaryCarbohydrates, unit: .gram(), from: startOfDay, to: now)) ?? 0
        let insulin = (try? await svc.sum(.insulinDelivery, unit: .internationalUnit(), from: startOfDay, to: now)) ?? 0
        let carbSamples = (try? await svc.samples(.dietaryCarbohydrates, from: startOfDay, to: now, ascending: true)) ?? []

        struct Grp { var carbs: Double; var first: Date }
        // Keyed by a stable meal id; the display name is localized on the way out.
        var groups: [String: Grp] = [:]
        for s in carbSamples {
            let g = s.quantity.doubleValue(for: .gram())
            let hr = cal.component(.hour, from: s.startDate)
            let key = hr < 4 ? "dinner" : hr < 11 ? "breakfast" : hr < 15 ? "lunch" : hr < 18 ? "snack" : "dinner"
            if var ex = groups[key] {
                ex.carbs += g
                if s.startDate < ex.first { ex.first = s.startDate }
                groups[key] = ex
            } else {
                groups[key] = Grp(carbs: g, first: s.startDate)
            }
        }
        let meals = ["breakfast", "lunch", "snack", "dinner"].compactMap { key -> Meal? in
            guard let grp = groups[key], grp.carbs > 0 else { return nil }
            return Meal(name: language.t("meal.\(key)"), carbs: Int(grp.carbs.rounded()),
                        time: timeFmt.string(from: grp.first))
        }
        snap.nutrition = Nutrition(carbs: Int(carbs.rounded()), carbsGoal: 200,
                                   insulinUnits: Int(insulin.rounded()), meals: meals)
    }

    // MARK: Events timeline (for the glucose detail view)

    private func buildEvents(_ snap: inout HealthSnapshot) {
        let today = cal.startOfDay(for: Date())
        func parse(_ s: String) -> Date {
            guard let t = timeFmt.date(from: s) else { return today }
            let c = cal.dateComponents([.hour, .minute], from: t)
            return cal.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: today) ?? today
        }
        var evs: [DayEvent] = []
        for m in snap.nutrition.meals {
            evs.append(DayEvent(date: parse(m.time), time: m.time,
                                text: language.t("meal.carbsLine", m.name, String(m.carbs)),
                                color: Theme.amber))
        }
        for w in snap.workouts {
            evs.append(DayEvent(date: parse(w.time), time: w.time,
                                text: "\(w.name) · \(profile.glucoseUnit.deltaAmount(Double(w.glucoseDelta)))",
                                color: w.glucoseDelta < 0 ? Theme.green : Theme.amber))
        }
        snap.events = evs.sorted { $0.date < $1.date }
    }

    // MARK: History (14-day)

    private func loadHistory(_ snap: inout HealthSnapshot, now: Date, massKg: Double) async {
        let start14 = cal.date(byAdding: .day, value: -13, to: cal.startOfDay(for: now))!

        let g14 = await glucoseReadings(from: start14, to: now)
        var byDay: [Date: [Double]] = [:]
        for r in g14 {
            byDay[cal.startOfDay(for: r.date), default: []].append(r.v)
        }
        let steps14 = (try? await svc.dailySums(.stepCount, unit: .count(), days: 14)) ?? [:]
        let wk14 = (try? await workouts(from: start14, to: now)) ?? []

        // Per-day workout MET·min (dose) and minutes, from Apple METs.
        var metMinByDay: [Date: Double] = [:]
        var minsByDay: [Date: Double] = [:]
        for w in wk14 {
            let key = cal.startOfDay(for: w.startDate)
            let mins = w.duration / 60
            metMinByDay[key, default: 0] += workoutMET(w, massKg: massKg) * mins
            minsByDay[key, default: 0] += mins
        }

        let days = (0..<14).compactMap { cal.date(byAdding: .day, value: $0, to: start14) }
        var tirTrend: [Double] = [], metMinPerDay: [Double] = [], stepsPerDay: [Double] = []
        var corr: [CorrPoint] = [], allGlucose: [Double] = []

        for d in days {
            let key = cal.startOfDay(for: d)
            let vals = byDay[key] ?? []
            let tirDay = vals.isEmpty ? 0 : Double(HealthMath.tir(vals, lowT: profile.glucoseLow, highT: profile.glucoseHigh).inRange)
            tirTrend.append(tirDay)
            metMinPerDay.append(metMinByDay[key] ?? 0)
            stepsPerDay.append(steps14[key] ?? 0)
            if !vals.isEmpty { allGlucose += vals }
            // correlation x = duration-weighted avg workout MET intensity that day
            let mins = minsByDay[key] ?? 0
            let intensity = mins > 0 ? (metMinByDay[key] ?? 0) / mins : 0
            if !vals.isEmpty && intensity > 0 {
                corr.append(CorrPoint(met: (intensity * 10).rounded() / 10, tirPct: tirDay))
            }
        }

        snap.metMinTrend = metMinPerDay      // MET·min trend is workout-based, independent of CGM

        guard !g14.isEmpty else { return }   // keep seeded glucose history if there's no CGM history yet

        snap.tirTrend = tirTrend
        snap.corr = corr

        let withData = tirTrend.filter { $0 > 0 }
        snap.avgTir14 = withData.isEmpty ? 0 : Int((withData.reduce(0, +) / Double(withData.count)).rounded())
        let last7 = Array(tirTrend.suffix(7)).filter { $0 > 0 }
        let prior7 = Array(tirTrend.prefix(7)).filter { $0 > 0 }
        let m7 = last7.isEmpty ? 0 : last7.reduce(0, +) / Double(last7.count)
        let mp = prior7.isEmpty ? 0 : prior7.reduce(0, +) / Double(prior7.count)
        snap.tirDeltaVsPrior = Int((m7 - mp).rounded())
        let mean14 = allGlucose.isEmpty ? 0 : allGlucose.reduce(0, +) / Double(allGlucose.count)
        snap.gmi = allGlucose.isEmpty ? 0 : HealthMath.gmi(meanMgdl: mean14)
        snap.avgGlucose14 = mean14.rounded()
        let daysWithWk = metMinPerDay.filter { $0 > 0 }
        snap.avgMet14 = daysWithWk.isEmpty ? 0 : Int((daysWithWk.reduce(0, +) / Double(daysWithWk.count)).rounded())
        snap.avgSteps14 = stepsPerDay.isEmpty ? 0 : Int((stepsPerDay.reduce(0, +) / Double(stepsPerDay.count)).rounded())
        snap.lowEvents14 = HealthMath.lowEvents(g14.map { $0.v }, lowT: profile.glucoseLow)
        // EASD Fig. 2 uses time below 3.9 mmol/L (70 mg/dL) — fixed, not the personal range.
        snap.tbr14 = Double(g14.filter { $0.v < 70 }.count) / Double(g14.count) * 100
        snap.workoutCount14 = wk14.count
    }
}
