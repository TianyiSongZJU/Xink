import AppKit
import QuartzCore

private final class CardMaterial: NSVisualEffectView {
    // Layer clipping alone does not clip the compositor's backdrop material.
    // A native stretchable mask also gives the window its rounded shadow.
    static let roundedMask: NSImage = {
        let image = NSImage(size: NSSize(width: 49, height: 49), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 24, yRadius: 24).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        image.resizingMode = .stretch
        return image
    }()
    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        }
    }
}

private final class CardSurface: NSView {
    var tint: NSColor = .controlBackgroundColor
    var opacity: CGFloat = 0.58
    var radius: CGFloat = 16
    var outlined = true
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        tint.withAlphaComponent(opacity).setFill()
        path.fill()
        if outlined {
            NSColor.separatorColor.withAlphaComponent(0.25).setStroke()
            path.lineWidth = 0.5
            path.stroke()
        }
    }
}

// This view owns presentation only. Network, Oink startup and retry behavior
// stay in main.swift; the only close timer is the existing bounded work item.
final class AddressNotice {
    private let width: CGFloat = 420
    private let accent = NSColor(calibratedRed: 1, green: 0.36, blue: 0.56, alpha: 1)
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?
    private var titleField: NSTextField?
    private var detailField: NSTextField?
    private var warningField: NSTextField?
    private var statusImage: NSImageView?
    private var badge: CardSurface?
    private var badgeField: NSTextField?
    private var spinner: NSProgressIndicator?
    private var closeTrack: CardSurface?
    private var closeFill: CALayer?
    private var footerTop: CGFloat = 280

    private func label(_ value: String, frame: NSRect, size: CGFloat,
                       weight: NSFont.Weight = .regular, color: NSColor = .labelColor,
                       wrapping: Bool = false) -> NSTextField {
        let field = wrapping ? NSTextField(wrappingLabelWithString: value) : NSTextField(labelWithString: value)
        field.frame = frame
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        if wrapping { field.maximumNumberOfLines = 3 }
        else { field.lineBreakMode = .byTruncatingTail }
        return field
    }

    private func state(_ text: String, symbol: String, color: NSColor, busy: Bool) {
        badge?.tint = color
        badge?.needsDisplay = true
        badgeField?.stringValue = text
        badgeField?.textColor = color
        statusImage?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
        statusImage?.contentTintColor = color
        spinner?.isHidden = !busy
        if busy { spinner?.startAnimation(nil) } else { spinner?.stopAnimation(nil) }
        if let detailField {
            detailField.frame.origin.x = busy ? 72 : 44
            detailField.frame.size.width = busy ? 304 : 332
        }
        layoutFooter()
    }

    private func layoutFooter() {
        guard let panel, let detailField, let closeTrack else { return }
        let measured = (detailField.stringValue as NSString).boundingRect(
            with: NSSize(width: detailField.frame.width, height: 1000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: detailField.font!])
        let textHeight = min(44, max(18, ceil(measured.height)))
        detailField.frame.size.height = textHeight
        closeTrack.frame.origin.y = footerTop + textHeight + 14
        let height = closeTrack.frame.maxY + 15
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        panel.setContentSize(NSSize(width: width, height: height))
        panel.setFrameOrigin(NSPoint(x: center.x - width / 2, y: center.y - height / 2))
    }

    func show(record: DeviceRecord?, isLocal: Bool = false) {
        dismissWork?.cancel()
        closeFill?.removeAllAnimations()
        warningField = nil
        let stale = record?.address.isPossiblyStale() == true
        let extra: CGFloat = stale ? 52 : 0
        footerTop = 280 + extra
        let height: CGFloat = 352 + extra
        let freshWindow = panel == nil
        let window = panel ?? NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        if !freshWindow {
            let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
            window.setContentSize(NSSize(width: width, height: height))
            window.setFrameOrigin(NSPoint(x: center.x - width / 2, y: center.y - height / 2))
        }
        window.title = "Xink"
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let content = CardMaterial(frame: NSRect(x: 0, y: 0, width: width, height: height))
        content.material = .popover
        content.blendingMode = .behindWindow
        content.state = .active
        content.maskImage = CardMaterial.roundedMask
        content.wantsLayer = true
        content.layer?.cornerRadius = 24
        content.layer?.cornerCurve = .circular
        content.layer?.masksToBounds = true
        content.layer?.borderWidth = 0.5
        content.effectiveAppearance.performAsCurrentDrawingAppearance {
            content.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        }
        window.contentView = content

        let icon = NSImageView(frame: NSRect(x: 20, y: 20, width: 40, height: 40))
        icon.image = NSImage(named: NSImage.applicationIconName)
        content.addSubview(icon)
        content.addSubview(label("Xink", frame: NSRect(x: 72, y: 29, width: 180, height: 22), size: 14, weight: .semibold))
        let badge = CardSurface(frame: NSRect(x: 326, y: 27, width: 70, height: 25))
        badge.radius = 12.5
        badge.opacity = 0.11
        badge.outlined = false
        content.addSubview(badge)
        let badgeField = label("", frame: NSRect(x: 326, y: 32, width: 70, height: 16), size: 10, weight: .semibold)
        badgeField.alignment = .center
        content.addSubview(badgeField)
        self.badge = badge
        self.badgeField = badgeField

        let image = NSImageView(frame: NSRect(x: 24, y: 78, width: 32, height: 32))
        image.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 26, weight: .medium)
        content.addSubview(image)
        statusImage = image
        let title = label(isLocal ? "本机地址已发布" : "正在连接 \(record?.platformName ?? "设备")",
                          frame: NSRect(x: 72, y: 78, width: 324, height: 32), size: 21, weight: .semibold)
        content.addSubview(title)
        titleField = title

        let surface = CardSurface(frame: NSRect(x: 24, y: 128, width: 372, height: 136))
        content.addSubview(surface)
        content.addSubview(label("校园网 IPv4", frame: NSRect(x: 44, y: 144, width: 332, height: 16), size: 11, weight: .medium, color: .secondaryLabelColor))
        let address = label(record?.ip ?? "未获取 IP", frame: NSRect(x: 44, y: 166, width: 332, height: 34), size: 25, weight: .medium)
        address.font = .monospacedSystemFont(ofSize: 25, weight: .medium)
        content.addSubview(address)
        let hostname = label(record?.hostname ?? "设备信息暂不可用", frame: NSRect(x: 44, y: 210, width: 332, height: 18), size: 12, color: .secondaryLabelColor)
        hostname.toolTip = record?.hostname
        content.addSubview(hostname)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let updated = record.map { formatter.string(from: Date(timeIntervalSince1970: TimeInterval($0.timestamp))) }
        let relative = record.map { IPUpdateTime.relative(timestamp: $0.timestamp) }
        let timestamp = label("更新于 \(relative ?? "未知时间")", frame: NSRect(x: 44, y: 234, width: 332, height: 17),
                              size: 11, weight: stale ? .medium : .regular, color: stale ? .systemOrange : .secondaryLabelColor)
        timestamp.toolTip = "\(updated ?? "未知") · \(TimeZone.current.identifier)"
        content.addSubview(timestamp)

        if stale {
            let warning = CardSurface(frame: NSRect(x: 24, y: 278, width: 372, height: 36))
            warning.tint = .systemOrange
            warning.opacity = 0.10
            warning.outlined = false
            warning.radius = 10
            content.addSubview(warning)
            let symbol = NSImageView(frame: NSRect(x: 44, y: 288, width: 16, height: 16))
            symbol.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "IP 记录较旧")
            symbol.contentTintColor = .systemOrange
            content.addSubview(symbol)
            let text = label("24 小时未更新，IP 可能已过期", frame: NSRect(x: 72, y: 287, width: 304, height: 18), size: 12, weight: .medium, color: .systemOrange)
            content.addSubview(text)
            warningField = text
            trace("Stale IP warning shown: record is at least 24 hours old.")
        }
        let spinner = NSProgressIndicator(frame: NSRect(x: 44, y: 283 + extra, width: 16, height: 16))
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        content.addSubview(spinner)
        self.spinner = spinner
        let detail = label(isLocal ? "正在查找其他设备…" : "正在连接 \(record?.hostname ?? "其他设备")…",
                           frame: NSRect(x: 72, y: 280 + extra, width: 304, height: 44), size: 12,
                           color: .secondaryLabelColor, wrapping: true)
        content.addSubview(detail)
        detailField = detail

        let track = CardSurface(frame: NSRect(x: 44, y: 334 + extra, width: 332, height: 3))
        track.radius = 1.5
        track.tint = .separatorColor
        track.opacity = 0.25
        track.outlined = false
        track.wantsLayer = true
        track.isHidden = true
        content.addSubview(track)
        let fill = CALayer()
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.position = CGPoint(x: 0, y: 1.5)
        fill.bounds = CGRect(x: 0, y: 0, width: 332, height: 3)
        fill.cornerRadius = 1.5
        track.layer?.addSublayer(fill)
        closeTrack = track
        closeFill = fill
        panel = window
        state(isLocal ? "已发布" : "连接中", symbol: isLocal ? "icloud.and.arrow.up" : "link", color: accent, busy: true)
        if freshWindow { window.center() }
        window.orderFrontRegardless()
        window.invalidateShadow()
        if let record { trace("IP notice shown: \(record.ip); updated: \(relative!) · \(updated!) (\(TimeZone.current.identifier))") }
    }

    func showResult(result: RunResult?, error: Error?, completion: @escaping () -> Void) {
        dismissWork?.cancel()
        let duration: TimeInterval = error == nil ? 3 : 8
        let color: NSColor
        if let error {
            trace("Failed: \(error.localizedDescription)")
            if panel == nil { show(record: nil) }
            titleField?.stringValue = "启动未完成"
            detailField?.stringValue = error.localizedDescription
            color = .systemRed
            state("需处理", symbol: "exclamationmark.circle.fill", color: color, busy: false)
        } else if case .connected(let peers) = result, let first = peers.first {
            show(record: first)
            titleField?.stringValue = peers.count == 1 ? "已连接 \(first.platformName)" : "已连接 \(peers.count) 台设备"
            detailField?.stringValue = "连接成功 · 3 秒后自动关闭"
            warningField?.stringValue = "记录较旧，本次连接已验证"
            color = .systemGreen
            state("已连接", symbol: "checkmark.circle.fill", color: color, busy: false)
        } else if case .ready(let local) = result {
            show(record: local, isLocal: true)
            titleField?.stringValue = "本机已就绪"
            detailField?.stringValue = "正在等待其他设备。对方启动后会主动连接。"
            color = .systemBlue
            state("已就绪", symbol: "antenna.radiowaves.left.and.right", color: color, busy: false)
        } else { return }
        closeTrack?.isHidden = false
        closeFill?.backgroundColor = color.withAlphaComponent(0.55).cgColor
        let countdown = CABasicAnimation(keyPath: "bounds.size.width")
        countdown.fromValue = 332
        countdown.toValue = 0
        countdown.duration = duration
        countdown.fillMode = .forwards
        countdown.isRemovedOnCompletion = false
        closeFill?.add(countdown, forKey: "autoClose")
        trace("Result shown: \(titleField?.stringValue ?? "")")
        let work = DispatchWorkItem { [weak self] in
            self?.panel?.close()
            self?.panel = nil
            trace("Result notice closed after \(Int(duration)) seconds; exiting.")
            completion()
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
