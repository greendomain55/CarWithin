import UIKit
import Network

/// NWG150 专版界面：
/// 主界面只保留「CarPlay 虚拟屏幕 → 启动按钮 → 画面尺寸」；
/// Wi-Fi 设置（含自动开始开关、Wi-Fi 状态、仪表地址）收进右上角弹窗。
final class NWG150ViewController: UIViewController, UITextFieldDelegate {
    private let receiver = NativeReceiver()
    private let sameDevice = SameDeviceProbe()
    private let keepAlive = BackgroundKeepAlive()
    private var identity: AccessoryIdentity?
    private var running = false
    private var framesReceived = 0

    private let startButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let logView = UITextView()
    private let videoSurface = H264Surface()
    private let previewContainer = UIView()
    private let sizeControl = ChoiceMenu(items: NWG150ViewController.sizeTitles)
    private let pathMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var autoStartPending = false
    /// 用户手动点过"停止"后，本次 Wi-Fi 会话内不再自动启动；Wi-Fi 断开后重新允许。
    private var userStopped = false

    private static let sizeTitles = [
        "自动（跟随仪表）", "1024×608 横屏（默认）", "800×480 横屏", "480×320 横屏",
        "480×624 竖屏", "640×854 竖屏", "800×1066 竖屏"
    ]
    private static let sizeFrames: [InstrumentFrameSize?] = [
        nil,
        InstrumentFrameSize(width: 1024, height: 608),
        InstrumentFrameSize(width: 800, height: 480),
        InstrumentFrameSize(width: 480, height: 320),
        InstrumentFrameSize(width: 480, height: 624),
        InstrumentFrameSize(width: 640, height: 854),
        InstrumentFrameSize(width: 800, height: 1066),
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "NWT150"
        view.backgroundColor = .systemBackground
        navigationController?.navigationBar.prefersLargeTitles = false
        let wifiButton = UIButton(type: .system)
        wifiButton.configuration = .bordered()
        wifiButton.configuration?.title = "Wi-Fi 设置"
        wifiButton.configuration?.cornerStyle = .capsule
        wifiButton.addTarget(self, action: #selector(showWiFiSettings), for: .touchUpInside)
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: wifiButton)
        buildLayout()
        loadIdentity()
        loadPrefs()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if path.status != .satisfied { self.userStopped = false }
            self.autoStartIfReady(trigger: "Wi-Fi 状态变化")
        }
        pathMonitor.start(queue: DispatchQueue(label: "NWG150.wifi"))
        wire()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        autoStartIfReady(trigger: "App 回到前台")
    }

    private func wire() {
        receiver.onLog = { [weak self] in self?.log($0) }
        receiver.onCfmotoState = { [weak self] message in
            guard let self, self.running else { return }
            self.statusLabel.text = message
            self.log(message)
        }
        receiver.onVideo = { [weak self] data, codec in
            guard let self else { return }
            self.framesReceived += 1
            if self.framesReceived % 30 == 0 {
                self.statusLabel.text = "CarPlay 画面输出中 · 已接收 \(self.framesReceived) 帧"
            }
            try? self.videoSurface.enqueue(accessUnit: data, codec: codec)
        }
        videoSurface.onTouches = { [weak self] points in
            self?.receiver.touches(source: "local", points)
        }
        videoSurface.onKeyframeNeeded = { [weak self] reason in
            self?.receiver.requestKeyFrame(reason: reason)
        }
        videoSurface.onLog = { [weak self] in self?.log($0) }
        receiver.onListening = { [weak self] port in
            guard let self, self.running, let identity = self.identity else { return }
            let address = ReceiverConfiguration.localIPv4Addresses().first ?? ""
            var config = self.configuration(localAddress: address)
            config.port = port
            self.sameDevice.start(configuration: config, identity: identity)
        }
        receiver.onControlConnected = { [weak self] in self?.sameDevice.didVerifyControl() }
        receiver.onFailure = { [weak self] in self?.stop() }
        sameDevice.onLog = { [weak self] in self?.log($0) }
        keepAlive.onLog = { [weak self] in self?.log($0) }
        sameDevice.onFinished = { [weak self] message in
            guard let self else { return }
            self.log(message)
            if self.running { self.stop() }
        }
    }

    // MARK: - 布局

    private func buildLayout() {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        // 1) CarPlay 虚拟屏幕：直接触摸这里就能操作 CarPlay（仪表不是触摸屏）。
        previewContainer.backgroundColor = .black
        previewContainer.layer.cornerRadius = 10
        previewContainer.clipsToBounds = true
        previewContainer.heightAnchor.constraint(equalToConstant: 320).isActive = true
        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(videoSurface)
        NSLayoutConstraint.activate([
            videoSurface.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            videoSurface.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            videoSurface.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            videoSurface.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
        ])
        stack.addArrangedSubview(previewContainer)

        // 2) 启动按钮
        startButton.configuration = .borderedProminent()
        startButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        startButton.setTitle("启动 CarPlay", for: .normal)
        startButton.addTarget(self, action: #selector(toggleStart), for: .touchUpInside)
        stack.addArrangedSubview(startButton)

        // 3) 画面尺寸（与数值同字体、同一行）
        let sizeLabel = UILabel()
        sizeLabel.text = "画面尺寸"
        sizeLabel.font = UIFont.systemFont(ofSize: 13, weight: .light)
        sizeLabel.textColor = .secondaryLabel
        sizeControl.selectedSegmentIndex = 0
        sizeControl.titleFont = UIFont.systemFont(ofSize: 13, weight: .light)
        let sizeRow = UIStackView(arrangedSubviews: [sizeLabel, sizeControl])
        sizeRow.axis = .horizontal
        sizeRow.alignment = .center
        sizeRow.spacing = 8
        stack.addArrangedSubview(sizeRow)

        logView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        logView.textColor = .secondaryLabel
        logView.backgroundColor = .tertiarySystemBackground
        logView.isEditable = false
        logView.layer.cornerRadius = 8
        logView.clipsToBounds = true
        logView.heightAnchor.constraint(equalToConstant: 240).isActive = true
        stack.addArrangedSubview(logView)

        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])
    }

    private func heading(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .headline)
        return label
    }

    // MARK: - Wi-Fi 设置 / 自动开始

    @objc private func showWiFiSettings() {
        let settings = WiFiSettingsViewController()
        settings.onSaved = { [weak self] in
            self?.log("Wi-Fi 设置已保存")
            self?.autoStartIfReady(trigger: "保存 Wi-Fi 后")
        }
        let navigation = UINavigationController(rootViewController: settings)
        navigation.modalPresentationStyle = .formSheet
        present(navigation, animated: true)
    }

    private func loadPrefs() {
        let defaults = UserDefaults.standard
        // NWT150 分支沿用原 NWG150 的 Bundle ID。旧版会把旧热点写入 UserDefaults，
        // 因此升级时只迁移仍在使用旧版出厂默认值的安装；用户自定义的配置不动。
        let migrationKey = "nwg150.nwt150DefaultsMigrated"
        if !defaults.bool(forKey: migrationKey) {
            let savedSSID = defaults.string(forKey: "nwg150.ssid")
            let savedPassword = defaults.string(forKey: "nwg150.password")
            let isLegacyDefault = savedSSID == WiFiSettingsViewController.legacyDefaultSSID
                && savedPassword == WiFiSettingsViewController.legacyDefaultPassword
                && !defaults.bool(forKey: "nwg150.open")
            if isLegacyDefault {
                defaults.set(WiFiSettingsViewController.defaultSSID, forKey: "nwg150.ssid")
                defaults.set(WiFiSettingsViewController.defaultPassword, forKey: "nwg150.password")
            }
            defaults.set(true, forKey: migrationKey)
        }
        if defaults.string(forKey: "nwg150.ssid") == nil {
            // 首次安装写入 NWT150 车机热点默认值，自动开始无需手填。
            defaults.set(WiFiSettingsViewController.defaultSSID, forKey: "nwg150.ssid")
            defaults.set(WiFiSettingsViewController.defaultPassword, forKey: "nwg150.password")
            defaults.set(false, forKey: "nwg150.open")
            defaults.set("36", forKey: "nwg150.channel")
        }
        sizeControl.selectedSegmentIndex = min(Self.sizeTitles.count - 1,
                                              max(0, defaults.integer(forKey: "nwg150.sizeIndex")))
    }

    /// Wi-Fi 连上车机（拿得到本机 Wi-Fi IP）、已保存 SSID、自动开始开关打开时自动启动。
    private func autoStartIfReady(trigger: String) {
        let defaults = UserDefaults.standard
        let autoStart = defaults.object(forKey: "nwg150.autoStart") as? Bool ?? true
        guard autoStart, !running, !autoStartPending, !userStopped, identity != nil else { return }
        guard let ssid = defaults.string(forKey: "nwg150.ssid"), !ssid.isEmpty else { return }
        guard ReceiverConfiguration.localIPv4Addresses().first != nil else { return }
        autoStartPending = true
        log("检测到 Wi-Fi 已连接（\(trigger)），1 秒后自动开始…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self else { return }
            self.autoStartPending = false
            let stillAuto = UserDefaults.standard.object(forKey: "nwg150.autoStart") as? Bool ?? true
            guard stillAuto, !self.running, self.identity != nil else { return }
            self.start()
        }
    }

    // MARK: - 启动 / 停止

    @objc private func toggleStart() {
        if running { stop(); return }
        start()
    }

    private func start() {
        guard !running else { return }
        guard let identity else {
            statusLabel.text = "缺少 MFi 身份，无法启动"
            return
        }
        view.endEditing(true)
        guard let address = ReceiverConfiguration.localIPv4Addresses().first else {
            statusLabel.text = "iPhone 未连接 Wi-Fi，请先加入仪表热点"
            return
        }
        var config = configuration(localAddress: address)
        do {
            try config.validate()
        } catch {
            statusLabel.text = error.localizedDescription
            return
        }
        framesReceived = 0
        running = true
        userStopped = false
        startButton.setTitle("停止", for: .normal)
        statusLabel.text = "正在启动 CarPlay…"
        UIApplication.shared.isIdleTimerDisabled = true
        if keepAlive.start() { log("后台保活已开启（切到后台不会停止）") }
        receiver.start(configuration: config, identity: identity)
        log("启动：本机 \(address) → 仪表 \(config.cfmotoAddress ?? "自动网关 .1")")
    }

    private func stop() {
        guard running else { return }
        running = false
        userStopped = true
        receiver.stop()
        sameDevice.stop()
        keepAlive.stop()
        videoSurface.reset()
        UIApplication.shared.isIdleTimerDisabled = false
        startButton.setTitle("启动 CarPlay", for: .normal)
        statusLabel.text = "已停止"
        log("已停止")
    }

    private func configuration(localAddress: String) -> ReceiverConfiguration {
        let defaults = UserDefaults.standard
        let ssid = (defaults.string(forKey: "nwg150.ssid") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let password = defaults.bool(forKey: "nwg150.open") ? "" : (defaults.string(forKey: "nwg150.password") ?? "")
        let channel = UInt8(defaults.string(forKey: "nwg150.channel") ?? "") ?? 36
        let index = min(Self.sizeFrames.count - 1, max(0, sizeControl.selectedSegmentIndex))
        let frame = Self.sizeFrames[index] ?? CfmotoOutput.learnedSize() ?? InstrumentFrameSize(width: 1024, height: 608)
        var config = ReceiverConfiguration(
            name: "NWG150",
            address: localAddress,
            ssid: ssid,
            password: password,
            deviceID: ReceiverConfiguration.persistentDeviceID())
        // CarPlay「我的车」显示车机名 NWG150；App 列表里的车机按钮 App 显示 moto骡拉。
        config.oemIconPNG = CarButtonIcon.data
        config.oemIconLabel = "moto骡拉"
        config.wifiChannel = channel
        config.audioEnabled = false
        config.width = frame.width
        config.height = frame.height
        config.maxFPS = 30
        config.videoCodec = .h264
        config.cfmotoAddress = nil
        config.cfmotoProfile = CfmotoProfile(width: frame.width, height: frame.height, fps: 30,
                                             bitrate: 3_000_000, label: "NWG150")
        config.tailingPhoneInfo = TailingPhoneInfo(
            package: Bundle.main.bundleIdentifier ?? "NWG150",
            versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
            model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            width: frame.width, height: frame.height, rotation: 1)
        return config
    }

    // MARK: - 杂项

    private func loadIdentity() {
        do {
            if let stored = try? AccessoryIdentityStore.load() {
                identity = stored
                log("已从 Keychain 载入 MFi 身份")
            } else {
                identity = try AccessoryIdentityStore.loadFromBundle()
                log("已从内置资源载入 MFi 身份")
            }
            statusLabel.text = "可以开始连接"
        } catch {
            identity = nil
            statusLabel.text = "尚未导入有效的 MFi 身份"
            log("MFi 身份加载失败：\(error.localizedDescription)")
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private func log(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.logView.text += "\(timestamp)  \(message)\n"
            self.logView.scrollRangeToVisible(NSRange(location: (self.logView.text as NSString).length, length: 0))
        }
        LocalDiagnosticLog.append("\(timestamp)  \(message)")
    }
}
