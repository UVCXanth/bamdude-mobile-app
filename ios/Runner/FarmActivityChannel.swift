import ActivityKit
import Flutter
import UIKit

@available(iOS 16.2, *)
enum FarmActivityChannel {
  private typealias Farm = Activity<FarmAttributes>

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "bamdude/farm_activity", binaryMessenger: messenger)
    let extensionURL = Bundle.main.builtInPlugInsURL?.appendingPathComponent("AstraActivity.appex")
    let embedded = extensionURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    // Keep calls in arrival order, including logout during an asynchronous update.
    var last: Task<Void, Never>?
    var started = false
    channel.setMethodCallHandler { call, result in
      guard embedded else { return result(false) }
      let previous = last
      let checkedAt = Date()
      last = Task { @MainActor in
        await previous?.value
        if call.method == "end" {
          for activity in Farm.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
          }
          started = false
          return result(true)
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return result(false) }
        if call.method == "available" { return result(true) }
        guard call.method == "update" else { return result(FlutterMethodNotImplemented) }
        let expires = checkedAt.addingTimeInterval(90)
        guard expires > Date(), UIApplication.shared.applicationState == .active,
              let counts = call.arguments as? [String: Int],
              let printing = counts["printing"], let ready = counts["ready"],
              let attention = counts["attention"], let offline = counts["offline"]
        else { return result(false) }

        let snapshot = FarmAttributes.ContentState(
          printing: printing, ready: ready, attention: attention, offline: offline, checkedAt: checkedAt, ukrainian: counts["ukrainian"] == 1)
        let content = ActivityContent(state: snapshot, staleDate: expires)
        if let existing = Farm.activities.first {
          await existing.update(content)
        } else {
          // Respect a dismissal for the rest of this active session.
          guard !started else { return result(false) }
          do {
            _ = try Farm.request(attributes: FarmAttributes(), content: content, pushType: nil)
          } catch {
            return result(false)
          }
        }
        started = true
        result(true)
      }
    }
  }
}
