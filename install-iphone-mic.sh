#!/bin/bash
# iPhone 마이크 연결: Mac 메뉴 막대 앱을 이 Mac에서 직접 빌드해 설치합니다.
# 사용법: bash ~/Downloads/install-iphone-mic.sh
set -euo pipefail

APP_NAME="iPhoneMicKeeper"
# 디스크의 파일 이름은 고정이고, Finder에는 시스템 언어에 맞는 이름이 표시됩니다.
APP="$HOME/Applications/macOS iPhone Mic Keeper.app"

# 시스템 언어 목록에서 지원하는 첫 언어를 고릅니다. 없으면 영어입니다.
UI_LANG="en"
for code in $(defaults read -g AppleLanguages 2>/dev/null | tr -d '(),"' || true); do
  case "$code" in
    ko*) UI_LANG="ko"; break ;;
    ja*) UI_LANG="ja"; break ;;
    en*) UI_LANG="en"; break ;;
  esac
done

case "$UI_LANG" in
  ko)
    MSG_MAC="이 스크립트는 Mac에서만 실행할 수 있어요."
    MSG_TOOLS="Apple 개발 도구가 필요해요. 지금 뜨는 창에서 '설치'를 누르고, 끝나면 같은 명령을 다시 실행해 주세요."
    MSG_BUILD="앱을 만드는 중이에요..."
    MSG_DONE="완료! 화면 위 메뉴 막대의 마이크 아이콘을 확인하세요."
    MSG_PATH="설치 위치:" ;;
  ja)
    MSG_MAC="このスクリプトはMacでのみ実行できます。"
    MSG_TOOLS="Appleの開発ツールが必要です。表示されるウインドウで「インストール」を押し、完了後に同じコマンドをもう一度実行してください。"
    MSG_BUILD="アプリを作成しています..."
    MSG_DONE="完了しました。画面上部のメニューバーにあるマイクのアイコンを確認してください。"
    MSG_PATH="インストール先:" ;;
  *)
    MSG_MAC="This script only runs on a Mac."
    MSG_TOOLS="Apple's developer tools are needed. Click Install in the window that opens, then run the same command again."
    MSG_BUILD="Building the app..."
    MSG_DONE="Done! Look for the microphone icon in the menu bar."
    MSG_PATH="Installed at:" ;;
esac

if [ "$(uname)" != "Darwin" ]; then
  echo "$MSG_MAC"
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1; then
  echo "$MSG_TOOLS"
  xcode-select --install || true
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/main.swift" <<'SWIFT'
import AppKit
import AVFoundation
import CoreAudio

// MARK: - CoreAudio

struct InputDevice {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isPhone: Bool
}

enum Audio {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        return AudioObjectPropertyAddress(mSelector: selector,
                                          mScope: scope,
                                          mElement: kAudioObjectPropertyElementMain)
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr,
              let result = value else { return nil }
        return result.takeRetainedValue() as String
    }

    static func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func inputs() -> [InputDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }

        var result: [InputDevice] = []
        for id in ids {
            var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr,
                  streamSize > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID) else { continue }
            let name = string(id, kAudioObjectPropertyName) ?? uid
            let transport = number(id, kAudioDevicePropertyTransportType) ?? 0
            let isPhone = transport == kAudioDeviceTransportTypeContinuityCaptureWired
                || transport == kAudioDeviceTransportTypeContinuityCaptureWireless
                || name.lowercased().contains("iphone")
                || name.contains("아이폰")
            result.append(InputDevice(id: id, uid: uid, name: name, isPhone: isPhone))
        }
        return result
    }

    static func defaultInput() -> AudioDeviceID? {
        return number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice)
    }

    @discardableResult
    static func setDefaultInput(_ id: AudioDeviceID) -> Bool {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var value = id
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                          UInt32(MemoryLayout<AudioDeviceID>.size), &value) == noErr
    }
}

// MARK: - 마이크를 열어 두는 부분 (받은 소리는 바로 버립니다)

func L(_ key: String) -> String {
    return NSLocalizedString(key, comment: "")
}

func L(_ key: String, _ name: String) -> String {
    return String(format: NSLocalizedString(key, comment: ""), name)
}

final class MicHolder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let sessionQueue = DispatchQueue(label: "mic.session")
    private let sampleQueue = DispatchQueue(label: "mic.samples")
    private let lock = NSLock()
    private var lastSample: Date?
    private var startedAt = Date()
    private var session: AVCaptureSession?
    private(set) var uid: String?

    func start(uid newUID: String, name: String) -> Bool {
        stop()
        guard let device = AVCaptureDevice(uniqueID: newUID) ?? find(name),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let newSession = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: sampleQueue)
        guard newSession.canAddInput(input), newSession.canAddOutput(output) else { return false }
        newSession.addInput(input)
        newSession.addOutput(output)
        lock.lock()
        lastSample = nil
        startedAt = Date()
        lock.unlock()
        session = newSession
        uid = newUID
        sessionQueue.async { newSession.startRunning() }
        return true
    }

    func stop() {
        uid = nil
        guard let old = session else { return }
        session = nil
        sessionQueue.async { old.stopRunning() }
    }

    func stopAndWait() {
        stop()
        sessionQueue.sync {}
    }

    var isReceiving: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let last = lastSample else { return false }
        return Date().timeIntervalSince(last) < 6
    }

    var isStalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        if let last = lastSample { return Date().timeIntervalSince(last) >= 6 }
        return Date().timeIntervalSince(startedAt) >= 15
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        lock.lock()
        lastSample = Date()
        lock.unlock()
    }

    private func find(_ name: String) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            types = [.microphone]
        } else {
            types = [.builtInMicrophone, .externalUnknown]
        }
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .audio, position: .unspecified)
        return found.devices.first { $0.localizedName == name }
    }
}

// MARK: - 메뉴 막대 앱

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let previousKey = "previousInputUID"
    private let holder = MicHolder()
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var toggleItem: NSMenuItem!
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var enabled = false
    private var retryDelay: TimeInterval = 5
    private var nextTry = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        toggleItem = NSMenuItem(title: L("toggle"), action: #selector(toggle), keyEquivalent: "")
        toggleItem.target = self
        let quit = NSMenuItem(title: L("quit"), action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        let menu = NSMenu()
        menu.addItem(statusLine)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(toggleItem)
        menu.addItem(quit)
        statusItem.menu = menu
        show(L("starting"), "mic")

        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                if granted {
                    self.turnOn()
                } else {
                    self.show(L("permission"),
                              "exclamationmark.triangle")
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if enabled { turnOff() }
        holder.stopAndWait()
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    @objc private func toggle() {
        if enabled {
            turnOff()
        } else if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            turnOn()
        }
    }

    private func turnOn() {
        guard !enabled else { return }
        enabled = true
        toggleItem.state = .on
        retryDelay = 5
        nextTry = Date.distantPast
        // 끌 때 되돌릴 수 있도록 원래 마이크를 기억합니다.
        let current = Audio.defaultInput()
        if let device = Audio.inputs().first(where: { $0.id == current }), !device.isPhone {
            UserDefaults.standard.set(device.uid, forKey: previousKey)
        }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Keep iPhone microphone connected")
        let newTimer = Timer(timeInterval: 2, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
        tick()
    }

    private func turnOff() {
        enabled = false
        toggleItem.state = .off
        timer?.invalidate()
        timer = nil
        holder.stop()
        // 원래 마이크 → 없으면 내장 마이크 → 그것도 없으면 아이폰이 아닌 다른 마이크로 되돌립니다.
        let others = Audio.inputs().filter { !$0.isPhone }
        let previous = UserDefaults.standard.string(forKey: previousKey)
        let target = others.first(where: { $0.uid == previous })
            ?? others.first(where: {
                Audio.number($0.id, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn
            })
            ?? others.first
        if let device = target { Audio.setDefaultInput(device.id) }
        if let token = activity { ProcessInfo.processInfo.endActivity(token) }
        activity = nil
        show(L("off"), "mic.slash")
    }

    @objc private func tick() {
        guard enabled else { return }
        guard let phone = Audio.inputs().first(where: { $0.isPhone }) else {
            holder.stop()
            show(L("searching"), "mic.badge.xmark")
            return
        }
        if Audio.defaultInput() != phone.id { Audio.setDefaultInput(phone.id) }

        if holder.uid == phone.uid {
            if holder.isReceiving {
                retryDelay = 5
                show(L("connected", phone.name), "mic.fill")
                return
            }
            if !holder.isStalled {
                show(L("connecting", phone.name), "mic")
                return
            }
            // 소리가 끊기면 간격을 늘려 가며 다시 연결합니다.
            holder.stop()
            nextTry = Date().addingTimeInterval(retryDelay)
            retryDelay = min(retryDelay * 2, 60)
        }
        show(L("waiting", phone.name), "mic.badge.xmark")
        guard Date() >= nextTry else { return }
        if holder.start(uid: phone.uid, name: phone.name) {
            show(L("connecting", phone.name), "mic")
        } else {
            nextTry = Date().addingTimeInterval(retryDelay)
            retryDelay = min(retryDelay * 2, 60)
        }
    }

    private func show(_ text: String, _ symbol: String) {
        guard statusLine.title != text else { return }
        statusLine.title = text
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
            ?? NSImage(systemSymbolName: "mic", accessibilityDescription: text)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = text
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
SWIFT

cat > "$WORK/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSHasLocalizedDisplayName</key><true/>
  <key>CFBundleIdentifier</key><string>local.iphonemickeeper</string>
  <key>CFBundleName</key><string>macOS iPhone Mic Keeper</string>
  <key>CFBundleDisplayName</key><string>macOS iPhone Mic Keeper</string>
  <key>CFBundleExecutable</key><string>iPhoneMicKeeper</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Used to keep the iPhone microphone connected. Audio is never saved.</string>
</dict>
</plist>
PLIST

mkdir -p "$WORK/en.lproj"
cat > "$WORK/en.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleName" = "macOS iPhone Mic Keeper";
"CFBundleDisplayName" = "macOS iPhone Mic Keeper";
"NSMicrophoneUsageDescription" = "Used to keep the iPhone microphone connected. Audio is never saved.";
STRINGS
cat > "$WORK/en.lproj/Localizable.strings" <<'STRINGS'
"toggle" = "Keep iPhone Mic Connected";
"quit" = "Quit";
"starting" = "Starting";
"permission" = "Microphone access is needed (System Settings → Privacy & Security → Microphone)";
"off" = "Off";
"searching" = "Looking for iPhone";
"connected" = "Connected: %@";
"connecting" = "Connecting: %@";
"waiting" = "Waiting to reconnect: %@";
STRINGS

mkdir -p "$WORK/ko.lproj"
cat > "$WORK/ko.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleName" = "iPhone 마이크 연결";
"CFBundleDisplayName" = "iPhone 마이크 연결";
"NSMicrophoneUsageDescription" = "iPhone 마이크 연결을 유지하기 위해 사용해요. 소리는 저장하지 않아요.";
STRINGS
cat > "$WORK/ko.lproj/Localizable.strings" <<'STRINGS'
"toggle" = "iPhone 마이크 연결 유지";
"quit" = "종료";
"starting" = "시작하는 중";
"permission" = "마이크 권한이 필요해요 (시스템 설정 → 개인정보 보호 및 보안 → 마이크)";
"off" = "꺼짐";
"searching" = "iPhone을 찾는 중";
"connected" = "연결됨: %@";
"connecting" = "연결하는 중: %@";
"waiting" = "다시 연결 대기 중: %@";
STRINGS

mkdir -p "$WORK/ja.lproj"
cat > "$WORK/ja.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleName" = "iPhoneマイク接続";
"CFBundleDisplayName" = "iPhoneマイク接続";
"NSMicrophoneUsageDescription" = "iPhoneのマイク接続を維持するために使用します。音声は保存しません。";
STRINGS
cat > "$WORK/ja.lproj/Localizable.strings" <<'STRINGS'
"toggle" = "iPhoneマイクの接続を維持";
"quit" = "終了";
"starting" = "起動中";
"permission" = "マイクへのアクセス許可が必要です(システム設定 → プライバシーとセキュリティ → マイク)";
"off" = "オフ";
"searching" = "iPhoneを探しています";
"connected" = "接続済み: %@";
"connecting" = "接続中: %@";
"waiting" = "再接続を待機中: %@";
STRINGS

echo "$MSG_BUILD"
xcrun swiftc -swift-version 5 -O "$WORK/main.swift" -o "$WORK/$APP_NAME"

pkill -x "$APP_NAME" 2>/dev/null && sleep 1 || true
# 새로 설치하면서 예전 이름으로 설치된 앱도 정리합니다.
rm -rf "$APP" "$HOME/Applications/iPhone Mic Connect.app" "$HOME/Applications/iPhoneMicKeeper.app" "$HOME/Applications/아이폰 마이크 연결.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$WORK/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp "$WORK/Info.plist" "$APP/Contents/Info.plist"
cp -R "$WORK/en.lproj" "$WORK/ko.lproj" "$WORK/ja.lproj" "$APP/Contents/Resources/"
codesign --force --sign - "$APP"

open "$APP"
echo "$MSG_DONE"
echo "$MSG_PATH $APP"
