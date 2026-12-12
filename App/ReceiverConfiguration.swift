import Foundation
import Darwin
import Security

/// NWG150 专版接收配置：只保留「iPhone CarPlay → PXC 仪表」需要的字段。
struct ReceiverConfiguration {
    var name = "NWG150"
    static let discoveryType = "_tds-carkit._tcp."
    var address: String
    var ssid: String
    var password: String
    var port: UInt16 = 7000
    var width = 480
    var height = 624
    var maxFPS = 30
    var videoCodec: VideoCodec = .h264
    var wifiChannel: UInt8 = 36
    var audioEnabled = false
    var rightHandDrive = false
    let deviceID: String
    /// 春风/本田仪表（MotoPlay / PXC）：手机监听 10920/10921/10922，向仪表 10930 探测。
    /// 留空表示自动取本机所在网段的网关（仪表热点一般是 .1）。
    var cfmotoAddress: String?
    var cfmotoProfile: CfmotoProfile?
    var tailingPhoneInfo: TailingPhoneInfo?
    /// 物理宽度（毫米），决定 CarPlay 图标密度。
    var widthPhysicalMM = CarPlayInfo.defaultWidthPhysicalMM
    /// CarPlay 画面在输出帧内的绘制区域；其余保持黑色。
    var viewArea = DisplayViewArea.full
    /// CarPlay 首页车机按钮图标（正方形 PNG ≤192px）；nil 表示不显示。
    var oemIconPNG: Data?
    var oemIconLabel = "NWG150"

    static func wifiIPv4Address() -> String? {
        localIPv4Addresses(interface: "en0").first
    }

    static func localIPv4Addresses(interface: String? = nil) -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var result: [String] = []
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            let name = String(cString: entry.pointee.ifa_name)
            guard interface == nil || interface == name,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(cString: host)
                if interface != nil && (value.hasPrefix("169.254.") || value.hasPrefix("0.")) { continue }
                if name == "en0" { result.insert(value, at: 0) }
                else { result.append(value) }
            }
        }
        return result
    }

    static func persistentDeviceID() -> String {
        if let existing = UserDefaults.standard.string(forKey: "receiverDeviceID") { return existing }
        var random = [UInt8](repeating: 0, count: 6)
        _ = SecRandomCopyBytes(kSecRandomDefault, random.count, &random)
        random[0] = (random[0] | 2) & 0xfe
        let value = random.map { String(format: "%02X", $0) }.joined(separator: ":")
        UserDefaults.standard.set(value, forKey: "receiverDeviceID")
        return value
    }

    func validate(requiresLocalAddress: Bool = true) throws {
        var parsed = in_addr()
        guard inet_pton(AF_INET, address, &parsed) == 1 else {
            throw ConfigurationError(CWL("请选择有效的 IPv4 地址。"))
        }
        if requiresLocalAddress && !Self.localIPv4Addresses().contains(address) {
            throw ConfigurationError(CWL("请选择属于本机当前网络连接的 IP 地址。"))
        }
        guard (64...4096).contains(width), (64...4096).contains(height), width % 2 == 0, height % 2 == 0,
              width * height <= 3840 * 2160, (30...60).contains(maxFPS), maxFPS % 5 == 0 else {
            throw ConfigurationError(CWL("请选择受支持的分辨率和帧率。"))
        }
        if let cfmotoAddress, !cfmotoAddress.isEmpty {
            var target = in_addr()
            guard inet_pton(AF_INET, cfmotoAddress, &target) == 1, cfmotoAddress != address,
                  !cfmotoAddress.hasPrefix("127."), !cfmotoAddress.hasPrefix("0."),
                  !cfmotoAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000,
                  !cfmotoAddress.hasSuffix(".0"), !cfmotoAddress.hasSuffix(".255") else {
                throw ConfigurationError(CWL("请输入仪表真实的 IPv4 地址（留空则自动取网关 .1）。"))
            }
        }
    }
}

struct ConfigurationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
