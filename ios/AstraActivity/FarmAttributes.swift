import ActivityKit
import Foundation

@available(iOS 16.2, *)
struct FarmAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    let printing: Int
    let ready: Int
    let attention: Int
    let offline: Int
    let checkedAt: Date
    let ukrainian: Bool?
  }
}
