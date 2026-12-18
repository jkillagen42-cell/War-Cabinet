import Foundation
import SwiftUI
import Observation

/// The single source of truth the whole app reads from.
///
/// Views observe this; nothing else holds campaign state. Every mutation goes
/// through a method here so that persistence and the audit trail stay in step.
@Observable
final class CabinetState {

    // MARK: Campaigns

    private(set) var campaigns: [Campaign] = []
    private(set) var activeCampaignID: UUID?
    private(set) var orders: [Order] = []
    private(set) var settings = AppSettings.default

    /// The most recently produced briefing, if the cabinet has met.
    private(set) var briefing: Briefing?

    /// A short line describing what just happened, for the status strip.
    private(set) var lastAction: String?

    private(set) var isLoaded = false
    private(set) var loadError: String?

    private let store = CampaignStore.shared
    /// The hand-in from the share extension: the app publishes the open round
    /// for it to show, and reads what it handed over.
    private let sharedInbox = ShareInbox()

    // MARK: Derived accessors

    var activeCampaign: Campaign? {
        guard let activeCampaignID else { return nil }
        return campaigns.first { $0.id == activeCampaignID }
    }

    var catalogueError: String? { UnitCatalogue.shared.loadError }

    var openOrders: [Order] {
        orders.filter { $0.status.isOpen }
    }

    /// Orders belonging to the active campaign, in the order the Order Centre
    /// displays them.
    var activeOrders: [Order] {
        orders
    }

    // MARK: Loading

    func load() async {
        do {
            let loaded = try await store.loadCampaigns()
            let loadedSettings = await store.loadSettings()

            campaigns = loaded
            settings = loadedSettings

            if let first = loaded.first {
                activeCampaignID = first.id
                orders = (try? await store.loadOrders(campaignID: first.id)) ?? []
            }
            isLoaded = true
        } catch {
            loadError = error.localizedDescription
            isLoaded = true
        }
        publishActiveRound()
    }

    /// Tells the share extension which round is open, so it can show the
    /// player which round a screenshot will be imported into.
    private func publishActiveRound() {
        guard let campaign = activeCampaign else {
            sharedInbox.clearActive()
            return
        }
        sharedInbox.publish(
            round: campaign.id,
            name: campaign.name,
            doctrine: campaign.nation.doctrine
        )
    }

    // MARK: Campaign lifecycle

    func createCampaign(name: String, doctrine: Doctrine) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var nation = NationProfile.unknown
        nation.doctrine = doctrine
        let campaign = Campaign(name: trimmed.isEmpty ? "Untitled Round" : trimmed, nation: nation)

        campaigns.insert(campaign, at: 0)
        activeCampaignID = campaign.id
        orders = []
        briefing = nil
        await persist(campaign)
        lastAction = "Opened \(campaign.name)"
        publishActiveRound()
    }

    func selectCampaign(_ id: UUID) async {
        activeCampaignID = id
        orders = (try? await store.loadOrders(campaignID: id)) ?? []
        briefing = nil
        publishActiveRound()
    }

    func deleteCampaign(_ id: UUID) async {
        campaigns.removeAll { $0.id == id }
        try? await store.delete(campaignID: id)
        if activeCampaignID == id {
            activeCampaignID = campaigns.first?.id
            if let next = activeCampaignID {
                orders = (try? await store.loadOrders(campaignID: next)) ?? []
            } else {
                orders = []
            }
        }
        lastAction = "Campaign deleted"
        publishActiveRound()
    }

    // MARK: Campaign mutation

    /// Applies a change to the active campaign and persists it.
    private func mutateActive(_ change: (inout Campaign) -> Void) async {
        guard let id = activeCampaignID,
              let index = campaigns.firstIndex(where: { $0.id == id }) else { return }
        change(&campaigns[index])
        campaigns[index].updatedAt = Date()
        await persist(campaigns[index])
    }

    private func persist(_ campaign: Campaign) async {
        do {
            try await store.save(campaign)
        } catch {
            loadError = error.localizedDescription
        }
    }

    func updateNation(_ update: (inout NationProfile) -> Void) async {
        await mutateActive { update(&$0.nation) }
        publishActiveRound()
    }

    func setObjectives(_ objectives: [String]) async {
        let cleaned = objectives
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        await mutateActive { $0.objectives = cleaned }
    }

    func addObjective(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await mutateActive { $0.objectives.append(trimmed) }
    }

    func removeObjective(at index: Int) async {
        await mutateActive { campaign in
            guard campaign.objectives.indices.contains(index) else { return }
            campaign.objectives.remove(at: index)
        }
    }

    func replaceProvinces(_ provinces: [ProvinceRecord]) async {
        await mutateActive { $0.provinces = provinces }
    }

    func replaceArmies(_ armies: [ArmyRecord]) async {
        await mutateActive { $0.armies = armies }
    }

    func replaceIntel(_ intel: [IntelReport]) async {
        await mutateActive { $0.intel = intel }
    }

    func addIntel(_ report: IntelReport) async {
        await mutateActive { $0.intel.append(report) }
    }

    /// Records a research entry. A later reading of the same unit and level
    /// replaces the earlier one, so the panel's latest figure is what is kept.
    func addResearch(_ entry: ResearchEntry) async {
        await mutateActive { campaign in
            campaign.research.removeAll {
                $0.unit.lowercased() == entry.unit.lowercased() && $0.level == entry.level
            }
            campaign.research.append(entry)
        }
    }

    /// Records a nation's relation. A later reading for the same nation
    /// replaces the earlier one.
    func addDiplomacy(_ entry: DiplomacyEntry) async {
        await mutateActive { campaign in
            campaign.diplomacy.removeAll { $0.nation.lowercased() == entry.nation.lowercased() }
            campaign.diplomacy.append(entry)
        }
    }

    /// Records a market offer. A later reading of the same offer — same
    /// resource, direction, quantity and price — replaces the earlier one.
    func addMarket(_ offer: MarketOffer) async {
        await mutateActive { campaign in
            campaign.market.removeAll {
                $0.resource == offer.resource && $0.direction == offer.direction
                    && $0.quantity == offer.quantity && $0.price == offer.price
            }
            campaign.market.append(offer)
        }
    }

    func setMarket(_ offers: [MarketOffer]) async {
        await mutateActive { $0.market = offers }
    }

    func setEconomy(_ economy: EconomySnapshot) async {
        await mutateActive { $0.economy = economy }
    }

    func setResearch(_ entries: [ResearchEntry]) async {
        await mutateActive { $0.research = entries }
    }

    func setDiplomacy(_ entries: [DiplomacyEntry]) async {
        await mutateActive { $0.diplomacy = entries }
    }

    func setProduction(_ items: [ProductionItem]) async {
        await mutateActive { $0.production = items }
    }

    func recordCollection(_ record: CollectionRecord) async {
        await mutateActive { $0.lastCollection = record }
    }

    // MARK: Cabinet

    /// Convenes the cabinet and drafts any new orders it produces.
    func conveneCabinet() async {
        guard let campaign = activeCampaign else { return }

        let result = Cabinet.convene(on: campaign)
        briefing = result

        let drafted = Cabinet.draftOrders(
            from: result,
            existing: activeOrders,
            settings: settings
        )

        if !drafted.isEmpty {
            orders.insert(contentsOf: drafted, at: 0)
            await persistOrders()
        }

        let count = result.openFindings.count
        lastAction = settings.emergencyStopEngaged
            ? "Cabinet met. Emergency stop is engaged — no orders drafted."
            : "Cabinet met: \(count) finding\(count == 1 ? "" : "s"), \(drafted.count) new order\(drafted.count == 1 ? "" : "s")."
    }

    // MARK: Orders

    func approve(_ orderID: UUID) async {
        guard !settings.emergencyStopEngaged else {
            lastAction = "Emergency stop is engaged. Disengage it under Settings to approve orders."
            return
        }
        updateOrder(orderID) { order in
            order.status = .approved
            order.decidedAt = Date()
        }
        await persistOrders()
        lastAction = "Order approved. Follow the guided steps to carry it out."
    }

    func reject(_ orderID: UUID, note: String = "") async {
        updateOrder(orderID) { order in
            order.status = .rejected
            order.decidedAt = Date()
            order.commanderNote = note.isEmpty ? nil : note
        }
        await persistOrders()
        lastAction = "Order rejected."
    }

    /// Records the Supreme Commander's modification and approves the revised
    /// form in one step.
    func modifyAndApprove(_ orderID: UUID, objective: String, note: String) async {
        guard !settings.emergencyStopEngaged else {
            lastAction = "Emergency stop is engaged. Disengage it under Settings to approve orders."
            return
        }
        updateOrder(orderID) { order in
            order.objective = objective
            order.commanderNote = note.isEmpty ? nil : note
            order.status = .approved
            order.decidedAt = Date()
        }
        await persistOrders()
        lastAction = "Order modified and approved."
    }

    func deferOrder(_ orderID: UUID) async {
        updateOrder(orderID) { order in
            order.status = .awaitingInformation
        }
        await persistOrders()
        lastAction = "Order deferred, awaiting more intelligence."
    }

    func markInProgress(_ orderID: UUID) async {
        updateOrder(orderID) { $0.status = .inProgress }
        await persistOrders()
    }

    func markCompleted(_ orderID: UUID) async {
        updateOrder(orderID) { order in
            order.status = .completed
            order.completedAt = Date()
        }
        await persistOrders()
        lastAction = "Order recorded as completed."
    }

    func markFailed(_ orderID: UUID, reason: String) async {
        updateOrder(orderID) { order in
            order.status = .failed
            order.failureReason = reason
            order.completedAt = Date()
        }
        await persistOrders()
        lastAction = "Order recorded as failed."
    }

    /// Records the Supreme Commander's judgement of whether an approved or
    /// completed order achieved its expected benefit. The outcome is kept
    /// on the order; nothing else in the campaign is changed, and no
    /// observation is touched.
    func recordOutcome(_ outcome: OrderOutcome, for orderID: UUID) async {
        guard let index = orders.firstIndex(where: { $0.id == orderID }) else { return }
        let status = orders[index].status
        guard status == .approved || status == .completed else {
            lastAction = "An outcome can be recorded on an approved or completed order."
            return
        }
        orders[index].outcome = outcome
        await persistOrders()
        switch outcome {
        case .achieved:
            lastAction = "Outcome recorded as achieved."
        case .notAchieved:
            lastAction = "Outcome recorded as not achieved."
        case .unknown:
            lastAction = "Outcome recorded as unknown: the benefit could not be told."
        }
    }

    /// Approves every pending, unexpired order after the caller has shown the
    /// itemised confirmation.
    func approveAllPending() async {
        guard !settings.emergencyStopEngaged else {
            lastAction = "Emergency stop is engaged."
            return
        }
        let now = Date()
        var count = 0
        for index in orders.indices where orders[index].status == .pending {
            guard !(orders[index].expiresAt.map { now > $0 } ?? false) else { continue }
            orders[index].status = .approved
            orders[index].decidedAt = now
            count += 1
        }
        await persistOrders()
        lastAction = "\(count) order\(count == 1 ? "" : "s") approved."
    }

    /// Expires anything past its deadline. Called when the Order Centre opens,
    /// so an order cannot be approved after it has stopped being relevant.
    func expireStaleOrders() async {
        let now = Date()
        var changed = false
        for index in orders.indices where orders[index].status == .pending {
            if let expiry = orders[index].expiresAt, now > expiry {
                orders[index].status = .expired
                changed = true
            }
        }
        if changed {
            await persistOrders()
        }
    }

    private func updateOrder(_ id: UUID, _ change: (inout Order) -> Void) {
        guard let index = orders.firstIndex(where: { $0.id == id }) else { return }
        change(&orders[index])
    }

    private func persistOrders() async {
        guard let campaignID = activeCampaignID else { return }
        do {
            try await store.saveOrders(activeOrders, campaignID: campaignID)
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Settings

    func updateSettings(_ change: (inout AppSettings) -> Void) async {
        change(&settings)
        try? await store.save(settings)
    }

    func engageEmergencyStop(_ engaged: Bool) async {
        await updateSettings { $0.emergencyStopEngaged = engaged }
        lastAction = engaged
            ? "Emergency stop engaged. The cabinet can advise but not propose."
            : "Emergency stop released."
    }

    // MARK: Interchange

    func exportActiveCampaign() async throws -> Data? {
        guard let campaign = activeCampaign else { return nil }
        return try await store.exportDocument(campaign: campaign, orders: activeOrders)
    }

    func importCampaign(from data: Data) async throws {
        let document = try await store.importDocument(data)
        var campaign = document.campaign
        // A round imported twice would otherwise collide on identity.
        if campaigns.contains(where: { $0.id == campaign.id }) {
            campaign.id = UUID()
            campaign.name = "\(campaign.name) (imported)"
        }
        campaigns.insert(campaign, at: 0)
        activeCampaignID = campaign.id
        // Orders travel with the round, so re-home them onto its identity.
        orders = document.orders.map { order in
            var copy = order
            copy.campaignID = campaign.id
            return copy
        }
        await persist(campaign)
        try await store.saveOrders(orders, campaignID: campaign.id)
        lastAction = "Imported \(campaign.name)"
        publishActiveRound()
    }

    // MARK: Shared screenshots

    /// Imports any screenshots the share extension handed over.
    ///
    /// Each share was taken only after the player tapped Import in the
    /// extension — that tap is the authorisation. The images are read through
    /// a collection session with the same Vision OCR, classification,
    /// extraction and provenance path as the in-app picker, and merged into
    /// the round the share was made for. A share is removed from the inbox
    /// only once it has been applied.
    @discardableResult
    func importPendingShares() async -> Int {
        let pending = sharedInbox.pending()
        guard !pending.isEmpty else { return 0 }

        var totalApplied = 0
        for share in pending {
            guard let campaign = campaigns.first(where: { $0.id == share.campaignID }) else {
                sharedInbox.remove(share.id)
                lastAction = "A shared screenshot was for a round no longer on this phone."
                continue
            }
            if activeCampaignID != campaign.id {
                await selectCampaign(campaign.id)
            }

            let session = CollectionSession(timeout: TimeInterval(settings.captureTimeoutSeconds))
            session.start()
            var applied = 0
            for name in share.images {
                guard let data = sharedInbox.imageData(named: name, in: share) else { continue }
                guard let result = await session.process(
                    imageData: data,
                    doctrine: campaign.nation.doctrine
                ) else { continue }
                applied += await applyExtraction(result)
            }
            session.finish()
            if let record = session.summary {
                await recordCollection(record)
            }
            sharedInbox.remove(share.id)
            totalApplied += applied
            lastAction = applied > 0
                ? "Imported \(applied) record\(applied == 1 ? "" : "s") from \(share.images.count) shared screenshot\(share.images.count == 1 ? "" : "s")."
                : "A shared screenshot of \(share.images.count) image\(share.images.count == 1 ? "" : "s") held nothing new."
        }
        return totalApplied
    }

    /// Merges an extraction into the active campaign, replacing records that
    /// describe the same thing and adding the rest.
    ///
    /// This is the one merging path: the in-app picker and a shared
    /// screenshot both apply through it.
    @discardableResult
    func applyExtraction(_ result: ExtractionResult) async -> Int {
        guard let campaign = activeCampaign else { return 0 }
        var applied = 0

        if let economy = result.economy {
            await setEconomy(economy)
            applied += 1
        }

        if !result.provinces.isEmpty {
            var provinces = campaign.provinces
            for incoming in result.provinces {
                if let index = provinces.firstIndex(where: {
                    $0.name.lowercased() == incoming.name.lowercased()
                }) {
                    var merged = incoming
                    merged.id = provinces[index].id
                    provinces[index] = merged
                } else {
                    provinces.append(incoming)
                }
            }
            await replaceProvinces(provinces)
            applied += result.provinces.count
        }

        if !result.armies.isEmpty {
            var armies = campaign.armies
            armies.append(contentsOf: result.armies)
            await replaceArmies(armies)
            applied += result.armies.count
        }

        if !result.production.isEmpty {
            var production = campaign.production
            production.append(contentsOf: result.production)
            await setProduction(production)
            applied += result.production.count
        }

        if !result.intel.isEmpty {
            for report in result.intel {
                await addIntel(report)
            }
            applied += result.intel.count
        }

        if !result.research.isEmpty {
            for entry in result.research {
                await addResearch(entry)
            }
            applied += result.research.count
        }

        if !result.diplomacy.isEmpty {
            for entry in result.diplomacy {
                await addDiplomacy(entry)
            }
            applied += result.diplomacy.count
        }

        if !result.market.isEmpty {
            for offer in result.market {
                await addMarket(offer)
            }
            applied += result.market.count
        }

        return applied
    }
}
