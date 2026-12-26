import UIKit
import Network

/// Wi-Fi 设置页：从主界面右上角按钮打开，保存后自动关闭。
/// 包含：Wi-Fi 名称/密码/信道、无密码开关、自动开始投屏开关，
/// 底部显示 Wi-Fi 连接状态与仪表地址（自动网关）。
final class WiFiSettingsViewController: UIViewController, UITextFieldDelegate {
    var onSaved: (() -> Void)?

    /// NWF150 车机热点默认值。
    static let defaultSSID = "NWF150-3a0cf1"
    static let defaultPassword = "70a15a82c7"
    /// 仅用于升级时识别仍在使用 NWG150 分支出厂默认值的安装。
    static let legacyDefaultSSID = "DIRECT-go-NWG150-785CF4"
    static let legacyDefaultPassword = "12345678"

    private let ssidField = UITextField()
    private let passwordField = UITextField()
    private let channelField = UITextField()
    private let openSwitch = UISwitch()
    private let autoStartSwitch = UISwitch()
    private let wifiStatusLabel = UILabel()
    private let dashboardLabel = UILabel()
    private let pathMonitor = NWPathMonitor(requiredInterfaceType: .wifi)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Wi-Fi 设置"
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "保存", style: .done,
                                                            target: self, action: #selector(save))
        buildForm()
        load()
        pathMonitor.pathUpdateHandler = { [weak self] _ in self?.refreshStatus() }
        pathMonitor.start(queue: DispatchQueue(label: "NWG150.wifi.settings"))
        refreshStatus()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshStatus()
    }

    private func buildForm() {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        stack.addArrangedSubview(row("Wi-Fi 名称（车机热点）", ssidField))
        passwordField.isSecureTextEntry = true
        stack.addArrangedSubview(row("密码（开放网络留空）", passwordField))
        stack.addArrangedSubview(row("信道（默认 36 即可）", channelField))
        stack.addArrangedSubview(switchRow("无密码网络", openSwitch))
        autoStartSwitch.addTarget(self, action: #selector(autoStartChanged), for: .valueChanged)
        stack.addArrangedSubview(switchRow("Wi-Fi 连上车机时自动开始投屏", autoStartSwitch))

        stack.addArrangedSubview(sectionTitle("状态"))
        wifiStatusLabel.font = .preferredFont(forTextStyle: .subheadline)
        wifiStatusLabel.textColor = .secondaryLabel
        wifiStatusLabel.numberOfLines = 0
        stack.addArrangedSubview(wifiStatusLabel)
        dashboardLabel.font = .preferredFont(forTextStyle: .subheadline)
        dashboardLabel.textColor = .secondaryLabel
        dashboardLabel.numberOfLines = 0
        stack.addArrangedSubview(dashboardLabel)

        let hint = UILabel()
        hint.text = "仪表地址留空时自动取本机网络的网关（通常是 192.168.x.1）。"
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.textColor = .tertiaryLabel
        hint.numberOfLines = 0
        stack.addArrangedSubview(hint)

        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
        ])
    }

    private func sectionTitle(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .headline)
        return label
    }

    private func row(_ title: String, _ field: UITextField) -> UIStackView {
        field.font = .preferredFont(forTextStyle: .body)
        field.borderStyle = .roundedRect
        field.delegate = self
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        let row = UIStackView(arrangedSubviews: [label, field])
        row.axis = .vertical
        row.spacing = 6
        return row
    }

    private func switchRow(_ title: String, _ toggle: UISwitch) -> UIStackView {
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        let row = UIStackView(arrangedSubviews: [label, toggle])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        return row
    }

    private func load() {
        let defaults = UserDefaults.standard
        ssidField.text = defaults.string(forKey: "nwg150.ssid") ?? Self.defaultSSID
        passwordField.text = defaults.string(forKey: "nwg150.password")
            ?? (defaults.bool(forKey: "nwg150.open") ? "" : Self.defaultPassword)
        openSwitch.isOn = defaults.bool(forKey: "nwg150.open")
        channelField.text = defaults.string(forKey: "nwg150.channel") ?? "36"
        autoStartSwitch.isOn = defaults.object(forKey: "nwg150.autoStart") as? Bool ?? true
    }

    private func refreshStatus() {
        let ip = ReceiverConfiguration.wifiIPv4Address()
            ?? ReceiverConfiguration.localIPv4Addresses().first
        let wifiText: String
        if let ip {
            wifiText = "Wi-Fi 状态：已连接 · 本机 IP \(ip)"
        } else {
            wifiText = "Wi-Fi 状态：未连接，请先在系统设置加入车机热点"
        }
        let dashboardText: String
        if let ip, let gateway = PxcConnection.gateway(for: ip) {
            dashboardText = "仪表地址：自动（\(gateway)）"
        } else {
            dashboardText = "仪表地址：自动（连上 Wi-Fi 后取网关 .1）"
        }
        DispatchQueue.main.async { [weak self] in
            self?.wifiStatusLabel.text = wifiText
            self?.dashboardLabel.text = dashboardText
        }
    }

    @objc private func autoStartChanged() {
        UserDefaults.standard.set(autoStartSwitch.isOn, forKey: "nwg150.autoStart")
    }

    @objc private func save() {
        view.endEditing(true)
        UserDefaults.standard.set(autoStartSwitch.isOn, forKey: "nwg150.autoStart")
        let defaults = UserDefaults.standard
        defaults.set((ssidField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), forKey: "nwg150.ssid")
        defaults.set(openSwitch.isOn ? "" : (passwordField.text ?? ""), forKey: "nwg150.password")
        defaults.set(openSwitch.isOn, forKey: "nwg150.open")
        defaults.set((channelField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), forKey: "nwg150.channel")
        onSaved?()
        dismiss(animated: true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}
