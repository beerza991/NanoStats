import Foundation

enum FanXPCConstants {
    static let machServiceName = "com.local.nanostats.fan"
    static let daemonPlistName = "com.local.nanostats.fan.plist"
    static let clientBundleID  = "com.local.nanostats"
}

struct FanCurvePayload: Codable {
    var sensor: String          // "cpu", "gpu", "max"
    var startTemp: Double
    var maxTemp: Double
    var minRpm: Int
    var maxRpm: Int
    var silentBelowStart: Bool
}

@objc(FanXPCProtocol)
protocol FanXPCProtocol {
    func getStatus(reply: @escaping (NSDictionary?, String?) -> Void)
    func setAuto(reply: @escaping (Bool, String?) -> Void)
    func setManual(targets: NSDictionary, reply: @escaping (Bool, String?) -> Void)
    func applyCurve(configData: Data, reply: @escaping (Bool, String?) -> Void)
    func stopAndRestore(reply: @escaping (Bool, String?) -> Void)
}
