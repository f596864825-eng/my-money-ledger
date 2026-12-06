import SwiftUI
import UIKit
import CoreData
import Photos
#if canImport(AppIntents)
import AppIntents
#endif
#if canImport(Intents)
import Intents
#endif

extension Notification.Name {
    static let assetLifeDidReceiveShortcutActivity = Notification.Name("assetLifeDidReceiveShortcutActivity")
}

// MARK: - Activity Dedup Key (防止同一事件被多入口重复消费)

@MainActor
enum ActivityDeduplicator {
    private static var seen: [String: Date] = [:]
    private static let dedupTTL: TimeInterval = 8.0
    private static let baseDedupTTL: TimeInterval = 1.6

    /// 返回 true 表示重复，应跳过。
    static func isDuplicate(primaryKey: String, baseKey: String) -> Bool {
        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value) < dedupTTL }

        if let lastPrimary = seen[primaryKey], now.timeIntervalSince(lastPrimary) < dedupTTL {
            return true
        }
        if let lastBase = seen[baseKey], now.timeIntervalSince(lastBase) < baseDedupTTL {
            return true
        }

        seen[primaryKey] = now
        seen[baseKey] = now
        return false
    }
}

private enum ShortcutEventIDBuilder {
    static func build(from source: String) -> String {
        let compact = source
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return String(fnv1a64(compact), radix: 16)
    }

    private static func fnv1a64(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        let prime: UInt64 = 0x100000001b3
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return hash
    }
}

enum ShortcutUserActivityBridge {
    @MainActor
    static func handle(_ userActivity: NSUserActivity, source: String) -> Bool {
        let type = userActivity.activityType
        let info = userActivity.userInfo ?? [:]
        print("[\(source)] userActivity type=\(type), userInfoKeys=\(Array(info.keys))")

        let imagePathFromInfo = info["imagePath"] as? String
        let deepLink = (info["deepLink"] as? String) ?? ""
        let interactionFingerprint = extractInteractionFingerprint(from: userActivity)
        let imageFingerprint = imagePathFromInfo.flatMap(fileFingerprint(at:))
            ?? interactionFingerprint
            ?? "no-image"
        let dedupKey = "\(type)|\(deepLink)|\(imageFingerprint)"
        let baseKey = "\(type)|\(deepLink)"

        if ActivityDeduplicator.isDuplicate(primaryKey: dedupKey, baseKey: baseKey) {
            print("[\(source)] dedup skip: \(dedupKey)")
            return true
        }

        let imagePath = imagePathFromInfo ?? extractPendingImagePath(from: userActivity)
        if let imagePath, !imagePath.isEmpty {
            ShortcutStorage.pendingRecordImagePath = imagePath
        }

        let action = (info["action"] as? String)?.lowercased()
        let deepLinkLower = deepLink.lowercased()
        let typeLower = type.lowercased()
        let isIOS15HomeFallback: Bool = {
            guard type == "com.assetlife.openHome" else { return false }
            if #available(iOS 16.0, *) { return false }
            return true
        }()

        let shouldOpenRecord = (
            type == "com.assetlife.shortcuts.addRecord" ||
            type == "com.assetlife.shortcuts.autoBill" ||
            type == "com.assetlife.addRecord" ||
            type == "com.assetlife.openRecord" ||
            isIOS15HomeFallback ||
            typeLower.contains("addrecord") ||
            typeLower.contains("autobill") ||
            (typeLower.contains("openrecord") && typeLower.contains("assetlife")) ||
            action?.contains("addrecord") == true ||
            action?.contains("autobill") == true ||
            action?.contains("openrecord") == true ||
            deepLinkLower.hasPrefix("assetlife://record")
        )

        guard shouldOpenRecord else { return false }
        if isIOS15HomeFallback {
            print("[\(source)] iOS15 fallback: treat openHome as addRecord")
        }
        ShortcutStorage.pendingAction = .addRecord
        NotificationCenter.default.post(name: .assetLifeDidReceiveShortcutActivity, object: nil)
        return true
    }

    static func extractPendingImagePath(from activity: NSUserActivity) -> String? {
        if let imagePath = activity.userInfo?["imagePath"] as? String, !imagePath.isEmpty {
            return imagePath
        }

        #if canImport(Intents)
        if let intent = activity.interaction?.intent {
            // File-based image parameter: INFile?
            if let file = selectorValue(from: intent as NSObject, selectorName: "image") as? INFile {
                return persistINFile(file)
            }
        }
        #endif

        return nil
    }

    static func extractInteractionFingerprint(from activity: NSUserActivity) -> String? {
        #if canImport(Intents)
        guard let intent = activity.interaction?.intent,
              let file = selectorValue(from: intent as NSObject, selectorName: "image") as? INFile else {
            return nil
        }
        let data = file.data
        guard !data.isEmpty else { return nil }
        let head = data.prefix(256)
        return ShortcutEventIDBuilder.build(from: "infile:\(data.count)|\(head.base64EncodedString())")
        #else
        return nil
        #endif
    }

    static func fileFingerprint(at path: String) -> String? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let filename = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        return ShortcutEventIDBuilder.build(from: "file:\(filename)|\(size)|\(modified)")
    }

    #if canImport(Intents)
    static func persistINFile(_ file: INFile) -> String? {
        let directory = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: ShortcutStorage.suiteName
        ) ?? FileManager.default.temporaryDirectory
        let filename = file.filename.isEmpty
            ? "shortcut-capture-\(UUID().uuidString).png"
            : "shortcut-capture-\(UUID().uuidString)-\(file.filename)"
        let targetURL = directory.appendingPathComponent(filename)

        let data = file.data
        guard !data.isEmpty else { return nil }
        do {
            try data.write(to: targetURL, options: .atomic)
            return targetURL.path
        } catch {
            return nil
        }
    }

    static func selectorValue(from object: NSObject, selectorName: String) -> Any? {
        let selector = NSSelectorFromString(selectorName)
        guard object.responds(to: selector), let unmanaged = object.perform(selector) else {
            return nil
        }
        return unmanaged.takeUnretainedValue()
    }
    #endif
}

@MainActor
final class AssetLifeSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        for activity in connectionOptions.userActivities {
            _ = ShortcutUserActivityBridge.handle(activity, source: "SceneDelegate(willConnect)")
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        _ = ShortcutUserActivityBridge.handle(userActivity, source: "SceneDelegate(continue)")
    }
}

// MARK: - AChai-style Intent Handler (runs in main app, not a separate extension)

@available(iOS 13.0, *)
final class AutoBillLegacyIntentHandler: NSObject, AutoBillLegacyIntentHandling {
    func handle(intent: AutoBillLegacyIntent) async -> AutoBillLegacyIntentResponse {
        let imageFile = intent.image
        print("[AutoBillHandler] handle called, image=\(imageFile != nil)")

        guard let imageFile else {
            print("[AutoBillHandler] No image file, returning failure")
            return AutoBillLegacyIntentResponse(code: .failure, userActivity: nil)
        }

        // Extract image data from INFile
        let imageData = imageFile.data

        guard !imageData.isEmpty, let image = UIImage(data: imageData) else {
            print("[AutoBillHandler] Empty or invalid image data (\(imageData.count) bytes)")
            return AutoBillLegacyIntentResponse(code: .failure, userActivity: nil)
        }

        print("[AutoBillHandler] Image loaded: \(image.size), running OCR...")

        // Run OCR
        let recognizedText: String
        do {
            recognizedText = try await ProductionOCRService.shared.recognizeText(from: image)
        } catch {
            print("[AutoBillHandler] OCR failed: \(error)")
            return await continueInApp(with: imageFile)
        }

        guard !recognizedText.isEmpty else {
            print("[AutoBillHandler] OCR returned empty text")
            return await continueInApp(with: imageFile)
        }

        print("[AutoBillHandler] OCR result: \(recognizedText.prefix(200))")

        // Parse transaction
        let parser = ProductionTransactionParserService()
        let parsedCandidates = parser.parse(recognizedText)
        guard let parsed = parser.bestCandidate(from: parsedCandidates),
              let amount = parsed.amount, amount > 0 else {
            print("[AutoBillHandler] No valid transaction parsed")
            return await continueInApp(with: imageFile)
        }

        // 快捷指令统一走“记一笔确认页”链路：不在 Intent 阶段自动落库，避免重复记账。
        let payloads = parsedCandidates.map(ParsedTransactionCandidatePayload.init(transaction:))
        let normalizedMerchant = (parsed.merchantName ?? parsed.toBiz ?? parsed.note ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let normalizedDate = parsed.date?.formatted(as: "yyyy-MM-dd") ?? ""
        let normalizedOCR = recognizedText
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let eventSeed = [
            parsed.billSource.rawValue,
            parsed.isIncome ? "income" : "expense",
            String(format: "%.2f", amount),
            normalizedDate,
            normalizedMerchant,
            String(normalizedOCR.prefix(240))
        ].joined(separator: "|")
        let eventID = ShortcutEventIDBuilder.build(from: eventSeed)

        let pendingParams = ShortcutStorage.PendingRecordParams(
            amount: parsed.amount,
            categoryKey: parsed.categoryKey,
            note: parsed.merchantName ?? parsed.toBiz ?? parsed.note,
            isIncome: parsed.isIncome,
            imagePath: nil,
            date: parsed.date.map { ISO8601DateFormatter().string(from: $0) },
            candidates: payloads,
            eventID: eventID
        )

        let resultText: String
        if parsedCandidates.count > 1 {
            resultText = "识别到 \(parsedCandidates.count) 笔，待你确认后入账"
        } else {
            resultText = "已识别 ¥\(String(format: "%.2f", amount))，待你确认后入账"
        }

        return await continueInApp(
            with: imageFile,
            result: resultText,
            pendingParams: pendingParams
        )
    }

    func confirm(intent: AutoBillLegacyIntent) async -> AutoBillLegacyIntentResponse {
        return AutoBillLegacyIntentResponse(code: .ready, userActivity: nil)
    }

    /// Open the app and navigate to record page, optionally with a result message.
    private func continueInApp(
        with file: INFile,
        result: String? = nil,
        pendingParams: ShortcutStorage.PendingRecordParams? = nil
    ) async -> AutoBillLegacyIntentResponse {
        let directory = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: ShortcutStorage.suiteName
        ) ?? FileManager.default.temporaryDirectory
        let targetURL = directory.appendingPathComponent("shortcut-capture-\(UUID().uuidString).png")

        let data = file.data
        let savedImagePath: String?
        do {
            try data.write(to: targetURL, options: .atomic)
            savedImagePath = targetURL.path
        } catch {
            print("[AutoBillHandler] Failed to persist fallback image: \(error)")
            savedImagePath = nil
        }

        await MainActor.run {
            ShortcutStorage.pendingAction = .addRecord
            if let pendingParams {
                ShortcutStorage.pendingRecordParams = pendingParams
            }
            if let savedImagePath {
                ShortcutStorage.pendingRecordImagePath = savedImagePath
            }
        }

        let activity = NSUserActivity(activityType: "com.assetlife.shortcuts.autoBill")
        activity.title = "自动记账"
        activity.userInfo = [
            "action": "com.assetlife.shortcuts.autoBill",
            "deepLink": "assetlife://record"
        ]

        let response = AutoBillLegacyIntentResponse(code: .continueInApp, userActivity: activity)
        response.result = result
        return response
    }

}

// MARK: - AppDelegate

@MainActor
final class AssetLifeAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        registerForCloudNotifications(application)
        return true
    }

    func registerForCloudNotifications(_ application: UIApplication = .shared) {
        guard PersistenceController.cloudRuntimeAvailable,
              PersistenceController.shared.bookkeepingCloudSyncEnabled else { return }
        // Silent CloudKit notifications do not require alert/badge/sound authorization.
        application.registerForRemoteNotifications()
        PersistenceController.shared.cloudSync.refreshAccountStatus()
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PersistenceController.shared.cloudSync.recordPushRegistration(error: nil)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PersistenceController.shared.cloudSync.recordPushRegistration(error: error)
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = AssetLifeSceneDelegate.self
        return configuration
    }

    // MARK: - AChai-style: handle intents directly in main app (no separate Intent Extension)

    func application(
        _ application: UIApplication,
        handlerFor intent: INIntent
    ) -> Any? {
        if intent is AutoBillLegacyIntent {
            print("[AppDelegate] handlerForIntent: returning AutoBillLegacyIntentHandler")
            return AutoBillLegacyIntentHandler()
        }
        print("[AppDelegate] handlerForIntent: unhandled intent type \(type(of: intent))")
        return nil
    }

    @MainActor
    func application(
        _ application: UIApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
    ) -> Bool {
        ShortcutUserActivityBridge.handle(userActivity, source: "AppDelegate(continue)")
    }
}

@main
struct AssetLifeApp: App {
    @UIApplicationDelegateAdaptor(AssetLifeAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var router = AppRouter()
    @StateObject private var persistenceController = PersistenceController.shared
    @StateObject private var theme = ThemeManager.shared

    @StateObject private var toastCenter = ToastCenter.shared

    @State private var screenshotBanner: ScreenshotBannerData?
    @State private var balanceSnapshot: BalanceSnapshotData?
    @State private var hasScheduledConsumption = false
    @State private var hasDonatedLegacyActivities = false
    @AppStorage("didMigrateLegacyShortcutDonations") private var didMigrateLegacyShortcutDonations = false

    init() {
        // Install or recover the packaged rule set before the UI can start an OCR workflow.
        _ = RuleUpdateService.shared.ensureLocalRulesAvailable()
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            PreferenceSyncCoordinator.shared.start(container: PersistenceController.shared.container)
        }
    }

    struct ScreenshotBannerData {
        let amount: Double
        let categoryKey: String?
        let isIncome: Bool
        let image: UIImage
        let date: Date?
        let candidates: [ParsedTransactionCandidatePayload]
        /// 截图里认出来的优惠。有的话点进记账页就是预填好的，用户确认一下即可。
        var discount: DiscountSuggestion? = nil
    }

    var body: some Scene {
        WindowGroup {
            if persistenceController.isStoreReady {
            ZStack(alignment: .top) {
                MainTabView()
                    .environmentObject(router)

                if let banner = screenshotBanner {
                    ScreenshotBannerView(
                        amount: banner.amount,
                        categoryKey: banner.categoryKey,
                        isIncome: banner.isIncome,
                        onTap: {
                            handleScreenshotBannerTap(banner)
                            screenshotBanner = nil
                        },
                        onDismiss: {
                            screenshotBanner = nil
                        },
                        discountHint: banner.discount.map { suggestion in
                            "原价 " + DiscountFormat.money(suggestion.originalAmount)
                                + " · 省 " + DiscountFormat.money(suggestion.discountAmount)
                                + "，点一下确认"
                        }
                    )
                    .zIndex(999)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let snapshot = balanceSnapshot {
                    BalanceSnapshotBannerView(
                        data: snapshot,
                        onApply: { edited in
                            applyBalanceSnapshot(snapshot, edited: edited)
                        },
                        onDismiss: {
                            balanceSnapshot = nil
                        }
                    )
                    // 卡片里的输入草稿是 @State，换一张新截图时必须重建视图，
                    // 否则会沿用上一张截图的草稿，看起来像「数字没更新」。
                    .id(snapshot.id)
                    .zIndex(999)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let toast = toastCenter.message {
                    ToastPill(message: toast)
                        .zIndex(1000)
                        .padding(.top, screenshotBanner == nil ? 8 : 76)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.22), value: toastCenter.message)
            .animation(.easeOut(duration: 0.22), value: balanceSnapshot?.id)
            .onAppear {
                if #available(iOS 16.0, *) {
                    AssetLifeShortcuts.updateAppShortcutParameters()
                    print("[Shortcuts] Registered \(AssetLifeShortcuts.appShortcuts.count) app shortcuts")
                }
                ensureScreenshotDetectionAuthorizationIfNeeded()
                migrateLegacyShortcutDonationsIfNeeded()
                donateLegacyActivitiesIfNeeded()
                consumePendingShortcutAction()
                refreshRulesSafely()
                refreshConfigSafely()
            }
            .onChange(of: scenePhase) { newPhase in
                if newPhase == .background {
                    ScreenshotDetector.shared.recordBackgroundTime()
                }
                guard newPhase == .active else { return }
                PreferenceSyncCoordinator.shared.refresh()
                appDelegate.registerForCloudNotifications()
                ensureScreenshotDetectionAuthorizationIfNeeded()
                consumePendingShortcutAction()
                checkForNewScreenshot()
                refreshRulesSafely()
                refreshConfigSafely()
            }
            .onReceive(NotificationCenter.default.publisher(for: .assetLifeDidReceiveShortcutActivity)) { _ in
                consumePendingShortcutAction()
            }
            .onOpenURL { url in
                router.handleDeepLink(url)
            }
            // Unified shortcut funnel: all onContinueUserActivity types go through the same bridge
            .onContinueUserActivity("com.assetlife.openHome") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(openHome)")
            }
            .onContinueUserActivity("com.assetlife.openRecord") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(openRecord)")
            }
            .onContinueUserActivity("com.assetlife.openStats") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(openStats)")
            }
            .onContinueUserActivity("com.assetlife.addRecord") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(addRecord)")
            }
            .onContinueUserActivity("com.assetlife.openAsset") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(openAsset)")
            }
            .onContinueUserActivity("com.assetlife.addAsset") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(addAsset)")
            }
            .onContinueUserActivity("com.assetlife.openWish") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(openWish)")
            }
            .onContinueUserActivity("com.assetlife.addWish") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(addWish)")
            }
            .onContinueUserActivity("com.assetlife.openProfile") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(openProfile)")
            }
            .onContinueUserActivity("com.assetlife.shortcuts.addRecord") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(shortcuts.addRecord)")
            }
            .onContinueUserActivity("com.assetlife.shortcuts.autoBill") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(shortcuts.autoBill)")
            }
            .onContinueUserActivity("com.assetlife.recordFromScreenshot") { activity in
                _ = ShortcutUserActivityBridge.handle(activity, source: "onContinue(recordFromScreenshot)")
            }
            .environment(\.managedObjectContext, persistenceController.container.viewContext)
            .preferredColorScheme(theme.preferredScheme)
            } else {
                PersistenceRecoveryView(controller: persistenceController)
            }
        }
    }

    @MainActor
    private func consumePendingShortcutAction() {
        guard !hasScheduledConsumption else { return }
        hasScheduledConsumption = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { @MainActor [self] in
            hasScheduledConsumption = false
            print(
                "[App] consumePendingShortcutAction: action=\(ShortcutStorage.pendingAction?.rawValue ?? "nil"), " +
                "hasParams=\(ShortcutStorage.pendingRecordParams != nil), " +
                "pendingImagePath=\(ShortcutStorage.pendingRecordImagePath ?? "nil")"
            )
            router.handlePendingShortcutAction()
        }
    }

    private func donateLegacyActivitiesIfNeeded() {
        guard !hasDonatedLegacyActivities else { return }
        hasDonatedLegacyActivities = true

        guard #unavailable(iOS 16.0) else { return }

        let activities: [(String, String, [String: Any])] = [
            (
                "com.assetlife.shortcuts.addRecord",
                "记一笔",
                [
                    "action": "com.assetlife.addRecord",
                    "deepLink": "assetlife://record"
                ]
            )
        ]

        for (type, title, userInfo) in activities {
            let activity = NSUserActivity(activityType: type)
            activity.title = title
            activity.userInfo = userInfo
            activity.isEligibleForSearch = true
            activity.isEligibleForPrediction = true
            activity.keywords = [title, "金库", "记账", "快捷指令"]
            activity.persistentIdentifier = NSUserActivityPersistentIdentifier(type)
            activity.becomeCurrent()
            activity.resignCurrent()
        }

        print("[Shortcuts] Donated legacy searchable activities for iOS15: addRecord only")
    }

    private func migrateLegacyShortcutDonationsIfNeeded() {
        guard #unavailable(iOS 16.0) else { return }
        guard !didMigrateLegacyShortcutDonations else { return }

        let staleIdentifiers = [
            NSUserActivityPersistentIdentifier("com.assetlife.shortcuts.autoBill"),
            NSUserActivityPersistentIdentifier("com.assetlife.shortcuts.addRecord.legacy"),
            NSUserActivityPersistentIdentifier("com.assetlife.shortcuts.autoBill.legacy")
        ]

        NSUserActivity.deleteSavedUserActivities(withPersistentIdentifiers: staleIdentifiers) {
            print("[Shortcuts] Removed stale legacy donated activities: autoBill")
        }

        didMigrateLegacyShortcutDonations = true
    }

    /// 相册权限被拒时只提示一次，避免每次切前台都弹。
    private let photoDeniedToastKey = "photoDeniedToastShown"

    private func notifyPhotoPermissionDenied() {
        guard !UserDefaults.standard.bool(forKey: photoDeniedToastKey) else { return }
        UserDefaults.standard.set(true, forKey: photoDeniedToastKey)
        toastCenter.show("没有相册权限，截图识别用不了。到「设置 → 金库 → 照片」里允许访问")
    }

    private func checkForNewScreenshot() {
        guard ScreenshotDetector.shared.isEnabled else { return }
        Task {
            let outcome = await ScreenshotDetector.shared.scanLatestScreenshot()
            let shot: ScreenshotDetector.DetectedScreenshot
            switch outcome {
            case .screenshot(let found):
                shot = found
                UserDefaults.standard.set(false, forKey: photoDeniedToastKey)
            case .permissionDenied:
                await MainActor.run { notifyPhotoPermissionDenied() }
                return
            case .disabled, .nothingNew:
                return
            }

            // 同一张截图只处理一次，否则每次切回前台都会重新识别、重复弹卡片
            guard !ScreenshotDetector.shared.hasProcessed(shot.identifier) else { return }

            let image = shot.image
            // Run OCR with spatial details on the screenshot
            guard let ocrResult = try? await ProductionOCRService.shared.recognizeTextWithDetails(from: image) else { return }
            // OCR 成功之后再标记，避免偶发的识别失败把这张截图永久跳过
            ScreenshotDetector.shared.markProcessed(shot.identifier)

            // 1) 先按余额页解析。这一步本身会主动跳过「有交易单号」的账单截图，
            //    所以不会把一笔支出误当成余额；反过来，账单页却可能被交易解析器
            //    读成一笔支出（比如把「本期应还」当成消费），所以余额优先更安全。
            let lines = ocrResult.lines.map { $0.text }
            let suggestions = BalanceSnapshotParser.parse(
                lines: lines,
                cards: MoneyAccountStore.shared.accounts.creditCards
            )
            if !suggestions.isEmpty {
                let data = BalanceSnapshotData.make(
                    suggestions: suggestions,
                    store: MoneyAccountStore.shared
                )
                await MainActor.run {
                    balanceSnapshot = data
                }
                return
            }

            // 2) 不是余额页，再按交易账单解析
            let parser = ProductionTransactionParserService()
            let parsedCandidates = parser.parse(ocrResult)
            guard let parsed = parser.bestCandidate(from: parsedCandidates),
                  let amount = parsed.amount, amount > 0 else { return }
            let payloads = parsedCandidates.map(ParsedTransactionCandidatePayload.init(transaction:))

            // 3) 同一张图里再找「原价 / 优惠 / 实付」。
            //    微信详情页同时有「原价 15.00」和「-14.70」，交易解析器偶尔会挑中 15.00，
            //    所以认到优惠之后把实付钉死，别让账记成原价。
            let discount = parsed.isIncome
                ? nil
                : DiscountParser.parse(lines: lines, paidHint: amount)
            let finalAmount = discount.map { DiscountParser.resolvedPaid(parsedAmount: amount, suggestion: $0) } ?? amount

            await MainActor.run {
                screenshotBanner = ScreenshotBannerData(
                    amount: finalAmount,
                    categoryKey: parsed.categoryKey,
                    isIncome: parsed.isIncome,
                    image: image,
                    date: parsed.date,
                    candidates: payloads,
                    discount: discount
                )
            }
        }
    }

    /// 采纳截图识别出来的余额：写入基准，并留一条可撤销的校准记录。
    /// `edited` 是用户在卡片上改过的金额（key 是 suggest 下标）；
    /// 识别错一位数字时，直接在卡片上改对再采用，不用先忽略再手填。
    private func applyBalanceSnapshot(_ data: BalanceSnapshotData, edited: [Int: Double]) {
        let store = MoneyAccountStore.shared
        var appliedCount = 0
        for (index, suggestion) in data.suggestions.enumerated() {
            // final 是 Swift 关键字，不能拿来当变量名
            var updated = suggestion
            if let value = edited[index] {
                if updated.owed != nil {
                    updated.owed = value
                } else {
                    updated.balance = value
                }
            }
            if store.apply(updated) {
                appliedCount += 1
            }
        }
        balanceSnapshot = nil
        if appliedCount > 0 {
            toastCenter.show("已按截图更新余额")
        } else {
            toastCenter.show("这次没有可更新的数字")
        }
    }

    /// Local-only build: rules are bundled in the app. No backend server is used,
    /// so remote rule/config refreshes are intentionally disabled.
    private func refreshRulesSafely() {
        // Disabled for local-only build
    }

    private func refreshConfigSafely() {
        // Disabled for local-only build
    }

    private func ensureScreenshotDetectionAuthorizationIfNeeded() {
        guard ScreenshotDetector.shared.isEnabled else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .notDetermined else { return }
        Task {
            _ = await ScreenshotDetector.shared.requestAuthorization()
        }
    }

    private func handleScreenshotBannerTap(_ banner: ScreenshotBannerData) {
        // Save image to App Group and trigger QuickRecordView
        if let data = banner.image.pngData() {
            let directory = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: ShortcutStorage.suiteName
            ) ?? FileManager.default.temporaryDirectory
            let targetURL = directory.appendingPathComponent("screenshot-detected-\(UUID().uuidString).png")
            try? data.write(to: targetURL, options: .atomic)

            ShortcutStorage.pendingRecordImagePath = targetURL.path
        }
        ShortcutStorage.pendingRecordParams = .init(
            amount: banner.amount,
            categoryKey: banner.categoryKey,
            note: nil,
            isIncome: banner.isIncome,
            date: banner.date.map { ISO8601DateFormatter().string(from: $0) },
            candidates: banner.candidates.isEmpty ? nil : banner.candidates,
            discount: banner.discount?.discountAmount,
            originalAmount: banner.discount?.originalAmount,
            discountSource: banner.discount?.source.rawValue,
            discountLabel: banner.discount?.label
        )
        ShortcutStorage.pendingAction = .addRecord
        router.handlePendingShortcutAction()
    }
}
